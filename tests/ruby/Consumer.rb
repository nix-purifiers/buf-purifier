require "proof/v1/answer_pb"
require "proof/common/v1/value_pb"
require "google/protobuf/timestamp_pb"
incoming = Proof::V1::Answer.decode(File.binread(ARGV.fetch(0)))
raise "bad native wire" unless incoming.value.number == 43 && incoming.observed.seconds == 123
outgoing = Proof::V1::Answer.new(
  value: Proof::Common::V1::Value.new(number: 42),
  observed: Google::Protobuf::Timestamp.new(seconds: 123)
)
File.binwrite(ARGV.fetch(1), Proof::V1::Answer.encode(outgoing))
puts "Ruby read native wire43 and wrote wire42"
