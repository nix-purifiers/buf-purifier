// SPDX-License-Identifier: MIT
#include <grpcpp/grpcpp.h>
#include <chrono>
#include <iostream>
#include "proof/v1/record.grpc.pb.h"

class RecordService final : public proof::v1::Record::Service {
    grpc::Status Compute(grpc::ServerContext *, const proof::v1::Request *request,
                         proof::v1::Reply *reply) override {
        reply->set_answer(request->value() + 1);
        return grpc::Status::OK;
    }
};

int main() {
    RecordService service;
    grpc::ServerBuilder builder;
    builder.RegisterService(&service);
    auto server = builder.BuildAndStart();
    if (!server) return 1;
    auto stub = proof::v1::Record::NewStub(server->InProcessChannel({}));
    grpc::ClientContext context;
    context.set_deadline(std::chrono::system_clock::now() + std::chrono::seconds(5));
    proof::v1::Request request;
    proof::v1::Reply reply;
    request.set_value(41);
    auto status = stub->Compute(&context, request, &reply);
    server->Shutdown();
    if (!status.ok() || reply.answer() != 42) return 1;
    std::cout << reply.answer() << '\n';
}
