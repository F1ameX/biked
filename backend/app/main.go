package main

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/url"
	"strconv"

	"biked/backend/shared"
	pb "biked/proto"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"google.golang.org/grpc"
)

type service struct {
	pb.UnimplementedApplicationServer
	db *pgxpool.Pool
}
type request struct {
	context.Context
	tx           pgx.Tx
	op, user, id string
	query        url.Values
	body         json.RawMessage
}
type problem struct {
	status int
	code   string
}

func (p problem) Error() string { return p.code }
func invalid() error            { return problem{422, "INVALID_FIELDS"} }
func (r request) one(sql string, args ...any) (any, error) {
	var b json.RawMessage
	e := r.tx.QueryRow(r.Context, sql, args...).Scan(&b)
	return b, e
}
func (r request) exec(sql string, args ...any) error {
	_, e := r.tx.Exec(r.Context, sql, args...)
	return e
}
func (r request) changed(sql string, args ...any) error {
	t, e := r.tx.Exec(r.Context, sql, args...)
	if e == nil && t.RowsAffected() == 0 {
		return pgx.ErrNoRows
	}
	return e
}
func respond(n int, v any) *pb.Result {
	out := &pb.Result{Status: int32(n)}
	if n != 204 {
		b, e := json.Marshal(v)
		if e != nil {
			panic(e)
		}
		out.Json = b
	}
	return out
}
func failure(e error) *pb.Result {
	p := problem{503, "SERVICE_UNAVAILABLE"}
	var pg *pgconn.PgError
	switch {
	case errors.As(e, &p):
	case errors.Is(e, pgx.ErrNoRows):
		p = problem{404, "NOT_FOUND"}
	case errors.As(e, &pg):
		switch pg.Code {
		case "23505":
			p = problem{409, "CONFLICT"}
		case "23503", "23514", "22P02", "22008", "22003":
			p = problem{422, "INVALID_FIELDS"}
		default:
			log.Printf("database error %s", pg.Code)
		}
	default:
		log.Printf("application: %v", e)
	}
	return respond(p.status, map[string]string{"code": p.code, "message": p.code})
}
func (s *service) Execute(ctx context.Context, in *pb.Operation) (*pb.Result, error) {
	if _, e := uuid.Parse(in.UserId); e != nil {
		return failure(problem{401, "INVALID_SESSION"}), nil
	}
	q, e := url.ParseQuery(in.Query)
	if e != nil {
		return failure(invalid()), nil
	}
	tx, e := s.db.Begin(ctx)
	if e != nil {
		return failure(e), nil
	}
	defer tx.Rollback(ctx)
	r := request{ctx, tx, in.OperationId, in.UserId, in.ResourceId, q, in.Json}
	v, n, e := r.dispatch()
	if e != nil {
		return failure(e), nil
	}
	if e = tx.Commit(ctx); e != nil {
		return failure(e), nil
	}
	return respond(n, v), nil
}
func (r request) page(sql string, args ...any) (any, error) {
	lim := 30
	if s := r.query.Get("limit"); s != "" {
		n, e := strconv.Atoi(s)
		if e != nil || n < 1 || n > 100 {
			return nil, invalid()
		}
		lim = n
	}
	offset := 0
	if s := r.query.Get("cursor"); s != "" {
		n, e := strconv.Atoi(s)
		if e != nil || n < 0 || n > 10000000 {
			return nil, invalid()
		}
		offset = n
	}
	// Integers above are parsed and bounded. Domain predicates always use bound parameters.
	rows, e := r.tx.Query(r.Context, sql+" LIMIT "+strconv.Itoa(lim+1)+" OFFSET "+strconv.Itoa(offset), args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	items := []json.RawMessage{}
	for rows.Next() {
		var b json.RawMessage
		if e = rows.Scan(&b); e != nil {
			return nil, e
		}
		items = append(items, b)
	}
	if e = rows.Err(); e != nil {
		return nil, e
	}
	out := map[string]any{"items": items}
	if len(items) > lim {
		out["items"] = items[:lim]
		out["next_cursor"] = strconv.Itoa(offset + lim)
	}
	return out, nil
}
func main() {
	db := shared.Database()
	defer db.Close()
	s := &service{db: db}
	go s.fitWorker()
	shared.Serve(shared.Env("APP_LISTEN", "127.0.0.1:50052"), func(g *grpc.Server) { pb.RegisterApplicationServer(g, s) })
}
