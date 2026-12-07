package main

import (
	"biked/backend/shared"
	pb "biked/proto"
	"context"
	"encoding/json"
	"errors"
	"github.com/jackc/pgx/v5"
	"google.golang.org/grpc/status"
	"log"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type fitInput struct {
	Client string  `json:"client_id"`
	Side   string  `json:"side_video_id"`
	Second string  `json:"second_video_id"`
	View   string  `json:"second_view"`
	Front  string  `json:"front_video_id"`
	Rear   string  `json:"rear_video_id"`
	Height float64 `json:"height_cm"`
	Model  string  `json:"bike_model"`
}

const fitView = `select jsonb_strip_nulls(jsonb_build_object('id',f.id,'status',f.status,'created_at',f.created_at,'result',f.result,'failure',f.failure,
 'previous_session_ids',array(select id from app.fit_sessions where user_id=$1 and created_at<f.created_at order by created_at desc))) from app.fit_sessions f where user_id=$1`

func (r request) mediaOwned(ids []string, purpose string) error {
	for _, id := range ids {
		var ok bool
		e := r.tx.QueryRow(r.Context, "select exists(select from app.media where id=$1 and owner_id=$2 and complete and purpose=$3)", id, r.user, purpose).Scan(&ok)
		if e != nil {
			return e
		}
		if !ok {
			return problem{403, "MEDIA_FORBIDDEN"}
		}
	}
	return nil
}
func (r request) fit() (any, error) {
	switch r.op {
	case "getBikeFitSessions":
		return r.page(fitView+" order by f.created_at desc,f.id", r.user)
	case "getBikeFitSessionsById":
		return r.one(fitView+" and f.id=$2", r.user, r.id)
	case "postBikeFitSessions":
		var in fitInput
		if json.Unmarshal(r.body, &in) != nil || in.Side == "" || in.Second == "" || in.Side == in.Second || (in.View != "front" && in.View != "rear") || in.Height <= 0 || strings.TrimSpace(in.Model) == "" {
			return nil, invalid()
		}
		if e := r.mediaOwned([]string{in.Side, in.Second}, "bikefit"); e != nil {
			return nil, e
		}
		var id string
		e := r.tx.QueryRow(r.Context, `insert into app.fit_sessions(user_id,client_id,payload) values($1,$2,$3) on conflict(user_id,client_id) do update set client_id=excluded.client_id where app.fit_sessions.payload=excluded.payload returning id`, r.user, in.Client, r.body).Scan(&id)
		if e != nil {
			return nil, replayError(e)
		}
		return r.one(fitView+" and f.id=$2", r.user, id)
	}
	return nil, invalid()
}
func (s *service) fitWorker() {
	conn := shared.Dial(shared.Env("ML_ADDR", "127.0.0.1:50053"))
	defer conn.Close()
	ml := pb.NewBikeFitClient(conn)
	timer := time.NewTicker(2 * time.Second)
	defer timer.Stop()
	for range timer.C {
		var id, lease string
		var raw []byte
		e := s.db.QueryRow(context.Background(), `with job as (select id from app.fit_sessions where status='queued' or (status='processing' and lease_until<now())
 order by created_at for update skip locked limit 1) update app.fit_sessions f set status='processing',lease=gen_random_uuid(),lease_until=now()+interval '6 minutes'
 from job where f.id=job.id returning f.id,f.lease,f.payload`).Scan(&id, &lease, &raw)
		if errors.Is(e, pgx.ErrNoRows) {
			continue
		}
		if e != nil {
			log.Printf("fit queue: %v", e)
			continue
		}
		var in fitInput
		_ = json.Unmarshal(raw, &in)
		front, rear := in.Second, ""
		if in.View == "rear" {
			front, rear = "", in.Second
		} else if in.Second == "" {
			// Finish jobs queued by the previous three-video client using its front clip.
			front = in.Front
			if front == "" {
				rear = in.Rear
			}
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
		previousSummary, e := s.previousFitSummary(ctx, id, in.Model)
		var res *pb.FitAnalysis
		if e == nil {
			res, e = ml.Analyze(ctx, &pb.FitRequest{SideId: in.Side, FrontId: front, RearId: rear,
				HeightCm: in.Height, BikeModel: in.Model, PreviousSummary: previousSummary})
		} else {
			log.Printf("fit history: %v", e)
		}
		cancel()
		state := "completed"
		var result, failure any
		if e != nil {
			state = "failed"
			reason := "Анализатор недоступен"
			if status.Code(e).String() == "FailedPrecondition" {
				reason = status.Convert(e).Message()
			}
			failure = map[string]string{"field": "video", "reason": reason}
		} else {
			result = map[string]any{"summary": res.Summary, "recommendations": res.Recommendations}
		}
		_, e = s.db.Exec(context.Background(), "update app.fit_sessions set status=$3,result=$4,failure=$5,lease=null,lease_until=null where id=$1 and lease=$2", id, lease, state, result, failure)
		if e != nil {
			log.Printf("fit completion: %v", e)
		}
	}
}

// Only compare with the most recent completed session for the same user and bike.
func (s *service) previousFitSummary(ctx context.Context, id, model string) (string, error) {
	var summary string
	err := s.db.QueryRow(ctx, `select coalesce(previous.result->>'summary','')
        from app.fit_sessions previous join app.fit_sessions current on current.id=$1
        where previous.user_id=current.user_id and previous.created_at<current.created_at
          and previous.status='completed' and lower(trim(previous.payload->>'bike_model'))=lower(trim($2))
        order by previous.created_at desc,previous.id desc limit 1`, id, model).Scan(&summary)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return summary, err
}

func (r request) media() (any, error) {
	var g shared.Grant
	var purpose string
	expires := time.Now().UTC().Add(10 * time.Minute)
	g.Expires = expires.Unix()
	if r.op == "postUploads" {
		var in struct {
			Purpose string
			MIME    string `json:"content_type"`
			Size    int64  `json:"size_bytes"`
		}
		if json.Unmarshal(r.body, &in) != nil || in.Size <= 0 || in.Size > 256<<20 {
			return nil, invalid()
		}
		if (in.Purpose == "bikefit" && in.MIME != "video/mp4" && in.MIME != "video/quicktime") || (in.Purpose != "bikefit" && in.MIME != "image/jpeg" && in.MIME != "image/png") {
			return nil, problem{415, "UNSUPPORTED_MEDIA"}
		}
		e := r.tx.QueryRow(r.Context, "insert into app.media(owner_id,purpose,content_type,size_bytes) values($1,$2,$3,$4) returning id", r.user, in.Purpose, in.MIME, in.Size).Scan(&g.ID)
		if e != nil {
			return nil, e
		}
		g.Method = "PUT"
		g.MIME = in.MIME
		g.Size = in.Size
		u, e := g.URL()
		return map[string]any{"file_id": g.ID, "put_url": u, "expires_at": expires, "required_headers": map[string]string{"Content-Type": g.MIME}}, e
	}
	var owner string
	var complete bool
	e := r.tx.QueryRow(r.Context, "select id,owner_id,purpose,content_type,size_bytes,complete from app.media where id=$1", r.id).Scan(&g.ID, &owner, &purpose, &g.MIME, &g.Size, &complete)
	if e != nil {
		return nil, e
	}
	if r.op == "putUploadsByIdCompletion" {
		if owner != r.user {
			return nil, problem{403, "MEDIA_FORBIDDEN"}
		}
		stat, e := os.Stat(filepath.Join(shared.Env("MEDIA_ROOT", "./.media"), g.ID))
		if e != nil || stat.Size() != g.Size {
			return nil, problem{409, "UPLOAD_INCOMPLETE"}
		}
		e = r.exec("update app.media set complete=true where id=$1", g.ID)
		return map[string]string{"id": g.ID}, e
	}
	if !complete {
		return nil, problem{404, "MEDIA_NOT_FOUND"}
	}
	if owner != r.user {
		var allowed bool
		e = r.tx.QueryRow(r.Context, `select exists(select from app.posts where $1=any(photos) and app.can_view($2,author_id,visibility))
 or exists(select from app.listings where $1=any(photos)) or exists(select from app.profiles where avatar_id=$1 and app.can_view($2,id,visibility))
 or exists(select from app.messages m join app.chats c on c.id=m.chat_id where m.photo_id=$1 and $2 in(c.a,c.b))`, g.ID, r.user).Scan(&allowed)
		if e != nil {
			return nil, e
		}
		if !allowed {
			return nil, problem{403, "MEDIA_FORBIDDEN"}
		}
	}
	g.Method = "GET"
	u, e := g.URL()
	return map[string]any{"file_id": g.ID, "read_url": u, "expires_at": expires}, e
}
