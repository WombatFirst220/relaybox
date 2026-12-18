import Foundation
import RelayboxCore
import RelayboxDienst

// rb-dienst – the optional Relaybox-Dienst for a server (docs/dienst.md). Everything lives in `RelayboxDienst`.
let code = DienstCLI.run(Array(CommandLine.arguments.dropFirst()), env: .process)
Console.flush()
exit(code)
