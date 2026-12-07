package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"

	"biked/api"
	"biked/backend/shared"
	pb "biked/proto"
	"github.com/getkin/kin-openapi/openapi3"
	"github.com/google/uuid"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

type gateway struct {
	auth pb.AuthClient
	app  pb.ApplicationClient
}

func fail(w http.ResponseWriter, n int, code string) {
	w.WriteHeader(n)
	_ = json.NewEncoder(w).Encode(map[string]string{"code": code, "message": code})
}
func rpcError(w http.ResponseWriter, err error) {
	s := status.Convert(err)
	n := map[codes.Code]int{codes.AlreadyExists: 409, codes.Unauthenticated: 401, codes.PermissionDenied: 403, codes.InvalidArgument: 422, codes.NotFound: 404}[s.Code()]
	if n == 0 {
		fail(w, 503, "SERVICE_UNAVAILABLE")
		return
	}
	fail(w, n, s.Message())
}
func (g gateway) route(op *openapi3.Operation) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		defer cancel()
		var uid string
		token := &pb.Token{}
		public := op.OperationID == "postAuthRegister" || op.OperationID == "postAuthSessions"
		if !public {
			scheme, val, ok := strings.Cut(r.Header.Get("Authorization"), " ")
			if !ok || !strings.EqualFold(scheme, "Bearer") || val == "" {
				fail(w, 401, "INVALID_SESSION")
				return
			}
			token.Value = val
			identity, e := g.auth.Verify(ctx, token)
			if e != nil {
				rpcError(w, e)
				return
			}
			uid = identity.UserId
		}
		id := r.PathValue("id")
		if id != "" {
			if _, e := uuid.Parse(id); e != nil {
				fail(w, 422, "INVALID_ID")
				return
			}
		}
		var body []byte
		if op.RequestBody != nil {
			var e error
			body, e = io.ReadAll(http.MaxBytesReader(w, r.Body, shared.MaxBody))
			if e != nil {
				var tooLarge *http.MaxBytesError
				if errors.As(e, &tooLarge) {
					fail(w, 413, "BODY_TOO_LARGE")
				} else {
					fail(w, 400, "INVALID_BODY")
				}
				return
			}
			var v any
			if json.Unmarshal(body, &v) != nil {
				fail(w, 400, "INVALID_JSON")
				return
			}
			sch := op.RequestBody.Value.Content.Get("application/json").Schema.Value
			if e = sch.VisitJSON(v); e != nil {
				fail(w, 422, "INVALID_FIELDS")
				return
			}
			if obj, ok := v.(map[string]any); ok {
				for key := range obj {
					if _, ok := sch.Properties[key]; !ok {
						fail(w, 422, "UNKNOWN_FIELD")
						return
					}
				}
			}
		}
		if public {
			var cred struct{ Login, Password string }
			if json.Unmarshal(body, &cred) != nil {
				fail(w, 400, "INVALID_JSON")
				return
			}
			input := &pb.Credentials{Login: cred.Login, Password: cred.Password}
			var s *pb.Session
			var e error
			if op.OperationID == "postAuthRegister" {
				s, e = g.auth.Register(ctx, input)
			} else {
				s, e = g.auth.Login(ctx, input)
			}
			if e != nil {
				rpcError(w, e)
				return
			}
			w.WriteHeader(201)
			_ = json.NewEncoder(w).Encode(map[string]string{"token": s.Token, "user_id": s.UserId, "expires_at": s.ExpiresAt})
			return
		}
		if op.OperationID == "deleteAuthSessionsCurrent" {
			if _, e := g.auth.Logout(ctx, token); e != nil {
				rpcError(w, e)
				return
			}
			w.WriteHeader(204)
			return
		}
		for _, ref := range op.Parameters {
			p := ref.Value
			if p.In != "query" {
				continue
			}
			raw := r.URL.Query().Get(p.Name)
			if raw == "" {
				if p.Required {
					fail(w, 422, "MISSING_QUERY")
					return
				}
				continue
			}
			s := p.Schema.Value
			var value any = raw
			if s.Type.Is("integer") {
				n, e := strconv.ParseInt(raw, 10, 53)
				if e != nil {
					fail(w, 422, "INVALID_QUERY")
					return
				}
				value = float64(n)
			}
			if s.Type.Is("array") {
				var a []any
				for _, part := range strings.Split(raw, ",") {
					n, e := strconv.ParseFloat(part, 64)
					if e != nil {
						fail(w, 422, "INVALID_QUERY")
						return
					}
					a = append(a, n)
				}
				value = a
			}
			if e := s.VisitJSON(value); e != nil {
				fail(w, 422, "INVALID_QUERY")
				return
			}
		}
		out, e := g.app.Execute(ctx, &pb.Operation{OperationId: op.OperationID, UserId: uid, ResourceId: id, Query: r.URL.RawQuery, Json: body})
		if e != nil {
			rpcError(w, e)
			return
		}
		w.WriteHeader(int(out.Status))
		_, _ = w.Write(out.Json)
	}
}
func main() {
	doc, e := api.Contract()
	if e != nil {
		log.Fatal(e)
	}
	auth := shared.Dial(shared.Env("AUTH_ADDR", "127.0.0.1:50051"))
	app := shared.Dial(shared.Env("APP_ADDR", "127.0.0.1:50052"))
	defer auth.Close()
	defer app.Close()
	g := gateway{pb.NewAuthClient(auth), pb.NewApplicationClient(app)}
	mux := http.NewServeMux()
	for path, item := range doc.Paths.Map() {
		for method, op := range item.Operations() {
			mux.HandleFunc(method+" /api/v1"+path, g.route(op))
		}
	}
	mux.HandleFunc("GET /api/v1/openapi.json", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(doc)
	})
	mediaRoutes(mux)
	server := &http.Server{Addr: shared.Env("HTTP_LISTEN", "127.0.0.1:8080"), Handler: mux, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 3 * time.Minute, WriteTimeout: 3 * time.Minute, IdleTimeout: 60 * time.Second}
	log.Fatal(server.ListenAndServe())
}
