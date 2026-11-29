package proof
import io.grpc.inprocess.InProcessServerBuilder
import io.grpc.inprocess.InProcessChannelBuilder
import kotlinx.coroutines.runBlocking
fun main() = runBlocking {
    val name = InProcessServerBuilder.generateName()
    val server = InProcessServerBuilder.forName(name).directExecutor().addService(
        object : RecordGrpcKt.RecordCoroutineImplBase() {
            override suspend fun compute(request: Request): Reply =
                Reply.newBuilder().setAnswer(request.value + 1).build()
        }).build().start()
    val channel = InProcessChannelBuilder.forName(name).directExecutor().build()
    try {
        val reply = RecordGrpcKt.RecordCoroutineStub(channel).compute(Request.newBuilder().setValue(41).build())
        check(reply.answer == 42)
        println(reply.answer)
    } finally {
        channel.shutdownNow()
        server.shutdownNow()
    }
}
