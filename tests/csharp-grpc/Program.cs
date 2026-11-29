// SPDX-License-Identifier: MIT
using System.Net;
using Grpc.Core;
using Grpc.Net.Client;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Proof.V1;

var builder = WebApplication.CreateSlimBuilder();
builder.Logging.ClearProviders();
builder.WebHost.ConfigureKestrel(options =>
    options.Listen(IPAddress.Loopback, 0, listen => listen.Protocols = HttpProtocols.Http2));
builder.Services.AddGrpc();
await using var app = builder.Build();
app.MapGrpcService<RecordHandler>();
await app.StartAsync();
using var channel = GrpcChannel.ForAddress(app.Urls.Single());
var client = new RecordService.RecordServiceClient(channel);
var reply = await client.ComputeAsync(new ComputeRequest { Value = 41 }, deadline: DateTime.UtcNow.AddSeconds(5));
if (reply.Answer != 42)
    throw new InvalidOperationException($"Unexpected RPC response {reply.Answer}");
Console.WriteLine(reply.Answer);
await app.StopAsync();

public sealed class RecordHandler : RecordService.RecordServiceBase
{
    public override Task<ComputeResponse> Compute(ComputeRequest request, ServerCallContext context) =>
        Task.FromResult(new ComputeResponse { Answer = request.Value + 1 });
}
