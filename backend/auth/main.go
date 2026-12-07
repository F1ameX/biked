package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"log"
	"strings"
	"time"
	"unicode/utf8"

	"biked/backend/shared"
	pb "biked/proto"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

type service struct {
	pb.UnimplementedAuthServer
	db    *pgxpool.Pool
	dummy []byte
}

func dbError(err error) error {
	log.Printf("auth database: %v", err)
	return status.Error(codes.Unavailable, "DATABASE_UNAVAILABLE")
}
func issue(ctx context.Context, tx pgx.Tx, id string) (*pb.Session, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return nil, status.Error(codes.Internal, "RANDOM_SOURCE")
	}
	token := base64.RawURLEncoding.EncodeToString(b)
	digest := sha256.Sum256([]byte(token))
	expiry := time.Now().UTC().Add(30 * 24 * time.Hour)
	_, err := tx.Exec(ctx, "insert into auth.sessions values ($1,$2,$3)", digest[:], id, expiry)
	if err != nil {
		return nil, dbError(err)
	}
	if err = tx.Commit(ctx); err != nil {
		return nil, dbError(err)
	}
	return &pb.Session{UserId: id, Token: token, ExpiresAt: expiry.Format(time.RFC3339)}, nil
}
func (s *service) Register(ctx context.Context, in *pb.Credentials) (*pb.Session, error) {
	login := strings.TrimSpace(in.Login)
	if login == "" || utf8.RuneCountInString(login) > 100 || len(in.Password) == 0 || len(in.Password) > 72 {
		return nil, status.Error(codes.InvalidArgument, "INVALID_CREDENTIALS_FORMAT")
	}
	hash, e := bcrypt.GenerateFromPassword([]byte(in.Password), bcrypt.DefaultCost)
	if e != nil {
		return nil, status.Error(codes.Internal, "HASH_FAILED")
	}
	tx, e := s.db.Begin(ctx)
	if e != nil {
		return nil, dbError(e)
	}
	defer tx.Rollback(ctx)
	var id string
	e = tx.QueryRow(ctx, "insert into auth.accounts(login,password_hash) values($1,$2) returning id", login, hash).Scan(&id)
	var pg *pgconn.PgError
	if errors.As(e, &pg) && pg.Code == "23505" {
		return nil, status.Error(codes.AlreadyExists, "LOGIN_TAKEN")
	}
	if e != nil {
		return nil, dbError(e)
	}
	if _, e = tx.Exec(ctx, "insert into app.profiles(id,display_name) values($1,$2)", id, login); e != nil {
		return nil, dbError(e)
	}
	return issue(ctx, tx, id)
}
func (s *service) Login(ctx context.Context, in *pb.Credentials) (*pb.Session, error) {
	var id string
	var hash []byte
	tx, e := s.db.Begin(ctx)
	if e != nil {
		return nil, dbError(e)
	}
	defer tx.Rollback(ctx)
	e = tx.QueryRow(ctx, "select id,password_hash from auth.accounts where lower(login)=lower($1) and not blocked", strings.TrimSpace(in.Login)).Scan(&id, &hash)
	if errors.Is(e, pgx.ErrNoRows) {
		hash = s.dummy
	} else if e != nil {
		return nil, dbError(e)
	}
	if bcrypt.CompareHashAndPassword(hash, []byte(in.Password)) != nil || id == "" || len(in.Password) > 72 {
		return nil, status.Error(codes.Unauthenticated, "INVALID_CREDENTIALS")
	}
	return issue(ctx, tx, id)
}
func (s *service) Verify(ctx context.Context, in *pb.Token) (*pb.Identity, error) {
	hash := sha256.Sum256([]byte(in.Value))
	var id string
	e := s.db.QueryRow(ctx, "select user_id from auth.sessions s join auth.accounts a on a.id=s.user_id where digest=$1 and expires_at>now() and not blocked", hash[:]).Scan(&id)
	if errors.Is(e, pgx.ErrNoRows) {
		return nil, status.Error(codes.Unauthenticated, "INVALID_SESSION")
	}
	if e != nil {
		return nil, dbError(e)
	}
	return &pb.Identity{UserId: id}, nil
}
func (s *service) Logout(ctx context.Context, in *pb.Token) (*pb.Empty, error) {
	hash := sha256.Sum256([]byte(in.Value))
	tag, e := s.db.Exec(ctx, "delete from auth.sessions where digest=$1", hash[:])
	if e != nil {
		return nil, dbError(e)
	}
	if tag.RowsAffected() == 0 {
		return nil, status.Error(codes.Unauthenticated, "INVALID_SESSION")
	}
	return &pb.Empty{}, nil
}
func main() {
	db := shared.Database()
	defer db.Close()
	dummy, e := bcrypt.GenerateFromPassword([]byte("unusable comparison value"), bcrypt.DefaultCost)
	if e != nil {
		log.Fatal(e)
	}
	shared.Serve(shared.Env("AUTH_LISTEN", "127.0.0.1:50051"), func(g *grpc.Server) { pb.RegisterAuthServer(g, &service{db: db, dummy: dummy}) })
}
