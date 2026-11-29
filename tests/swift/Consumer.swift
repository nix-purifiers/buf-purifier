// SPDX-License-Identifier: MIT
import Foundation
import ProofSchemas

let args = CommandLine.arguments
let incoming = try Proof_V1_Answer(serializedBytes: Data(contentsOf: URL(fileURLWithPath: args[1])))
precondition(incoming.value.number == 43 && incoming.observed.seconds == 123)
var outgoing = incoming
outgoing.value.number = 42
try outgoing.serializedData().write(to: URL(fileURLWithPath: args[2]))
print("Swift read native wire43 and wrote wire42")
