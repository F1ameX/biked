package shared

import (
	"context"
	"log"
	"net"
	"os"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
)

func Env(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
func Database() *pgxpool.Pool {
	dsn := os.Getenv("DATABASE_URL")
	if dsn == "" {
		log.Fatal("DATABASE_URL is required")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		log.Fatal(err)
	}
	if err = pool.Ping(ctx); err != nil {
		log.Fatal(err)
	}
	return pool
}

const MaxBody = 8 << 20

func Dial(addr string) *grpc.ClientConn {
	c, e := grpc.NewClient(addr, grpc.WithTransportCredentials(insecure.NewCredentials()), grpc.WithDefaultCallOptions(grpc.MaxCallRecvMsgSize(MaxBody+4096), grpc.MaxCallSendMsgSize(MaxBody+4096)))
	if e != nil {
		log.Fatal(e)
	}
	return c
}
func Serve(addr string, register func(*grpc.Server)) {
	listener, e := net.Listen("tcp", addr)
	if e != nil {
		log.Fatal(e)
	}
	server := grpc.NewServer(grpc.MaxRecvMsgSize(MaxBody+4096), grpc.MaxSendMsgSize(MaxBody+4096))
	register(server)
	log.Printf("gRPC listening on %s", listener.Addr())
	log.Fatal(server.Serve(listener))
}
