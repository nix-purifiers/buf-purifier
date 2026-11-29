import proof.common.v1.value
import proof.v1.Answer
import proof.v1.answer
import com.google.protobuf.Timestamp
import java.nio.file.Files
import java.nio.file.Path

fun main(args: Array<String>) {
    val incoming = Answer.parseFrom(Files.readAllBytes(Path.of(args[0])))
    check(incoming.value.number == 43 && incoming.observed.seconds == 123L)
    val result = answer {
        value = value { number = 42 }
        observed = Timestamp.newBuilder().setSeconds(123).build()
        labels += "kotlin-dsl"
    }
    Files.write(Path.of(args[1]), result.toByteArray())
    println("Kotlin DSL read wire43 and wrote wire42 with a repeated field")
}
