using Google.Protobuf;
using Google.Protobuf.WellKnownTypes;
using Proof.V1;
using Proof.Common;
var native = Answer.Parser.ParseFrom(File.ReadAllBytes(args[0]));
if (native.Value.Number != 43 || native.Observed.Seconds != 123)
    throw new Exception("native message differs");
var outgoing = new Answer { Value = new Proof.Common.Value { Number = 42 }, Observed = new Timestamp { Seconds = 123 } };
File.WriteAllBytes(args[1], outgoing.ToByteArray());
Console.WriteLine("C# read native wire43 and emitted wire42");
