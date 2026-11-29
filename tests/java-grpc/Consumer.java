package proof;
import io.grpc.inprocess.InProcessChannelBuilder;
import io.grpc.inprocess.InProcessServerBuilder;
import io.grpc.stub.StreamObserver;

public class Consumer {
    public static void main(String[] args) throws Exception {
        var name = InProcessServerBuilder.generateName();
        var server = InProcessServerBuilder.forName(name).directExecutor().addService(new RecordGrpc.RecordImplBase() {
            @Override public void compute(Request input, StreamObserver<Reply> output) {
                output.onNext(Reply.newBuilder().setAnswer(input.getValue() + 1).build());
                output.onCompleted();
            }
        }).build().start();
        var channel = InProcessChannelBuilder.forName(name).directExecutor().build();
        try {
            int reply = RecordGrpc.newBlockingStub(channel).compute(Request.newBuilder().setValue(41).build()).getAnswer();
            if (reply != 42) throw new IllegalStateException("gRPC reply " + reply);
            System.out.println(reply);
        } finally {
            channel.shutdownNow();
            server.shutdownNow();
        }
    }
}
