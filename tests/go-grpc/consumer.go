package main

import (
	"context"
	proof "example.test/grpcproof/lib"
	"fmt"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/test/bufconn"
	"net"
	"time"
)

type service struct {
	proof.UnimplementedRecordServer
}

func (service) Compute(_ context.Context, request *proof.Request) (*proof.Reply, error) {
	return &proof.Reply{Answer: request.GetValue() + 1}, nil
}
func main() {
	lis := bufconn.Listen(1024 * 1024)
	srv := grpc.NewServer()
	proof.RegisterRecordServer(srv, service{})
	go srv.Serve(lis)
	defer srv.Stop()
	c, err := grpc.NewClient("passthrough:///bufconn", grpc.WithContextDialer(func(ctx context.Context, _ string) (net.Conn, error) { return lis.DialContext(ctx) }), grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		panic(err)
	}
	defer c.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	reply, err := proof.NewRecordClient(c).Compute(ctx, &proof.Request{Value: 41})
	if err != nil {
		panic(err)
	}
	if reply.GetAnswer() != 42 {
		panic(reply)
	}
	fmt.Println(reply.GetAnswer())
}
