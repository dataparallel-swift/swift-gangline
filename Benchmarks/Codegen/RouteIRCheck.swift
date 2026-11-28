// Copyright (c) 2026 The Gangline project authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation

private func checkRoutes(in ir: String) throws {
    let functions = try functionBodies(in: ir)
    let callPattern = #"^[ \t]+(?:%\S+ = )?(?:(?:musttail|tail|notail) )?(?:call|invoke|callbr)\b[^\n]*"#
    let directCall = #"@"# + irSymbol + #"\("#
    let arc = #"^swift_(?:(?:retain|release)(?:_n)?|bridgeObjectRetain|bridgeObjectRelease)$"#
    for storage in ["Borrowed", "Array"] {
        for operation in ["Gather", "ScatterAdd"] {
            let marker = "visible\(storage)Route\(operation)"
            let bodies = functions.filter { $0.key.contains(marker) }.values
            guard bodies.count == 1, let body = bodies.first else {
                throw Diagnostic(description: "expected one definition of \(marker)")
            }
            guard try matches(#"\balloca\b"#, body).isEmpty else {
                throw Diagnostic(description: "\(marker) retained intermediate stack storage")
            }
            var setupARC = 0
            for match in try matches(callPattern, body) {
                let call = match[0]
                if let callee = try matches(directCall, call).first?[1] {
                    if try !matches(arc, callee).isEmpty {
                        setupARC += 1
                    } else if !callee.hasPrefix("llvm.") || callee.hasPrefix("llvm.mem") {
                        throw Diagnostic(description: "\(marker) retained unexpected call \(callee)")
                    }
                } else if try matches(#"\basm sideeffect "#, call).isEmpty {
                    throw Diagnostic(description: "\(marker) retained indirect dispatch: \(call)")
                }
            }

            let loop = try loopBlocks(in: body).values.joined(separator: "\n")
            guard try matches(#"@swift_"#, loop).isEmpty else {
                throw Diagnostic(description: "\(marker) retained ARC in its loop")
            }
            guard storage != "Borrowed" || setupARC == 0 else {
                throw Diagnostic(description: "\(marker) retained ARC for borrowed storage")
            }
            let arithmetic = operation == "Gather" ? "fmul" : "fadd"
            for pattern in [#"load (i64|<[0-9]+ x i64>)"#, #"load (double|<[0-9]+ x double>)"#,
                            #"store (double|<[0-9]+ x double>)"#, arithmetic + #" (double|<[0-9]+ x double>)"#]
            {
                guard try !matches(pattern, loop).isEmpty else {
                    throw Diagnostic(description: "\(marker) loop did not expose \(pattern)")
                }
            }
            print("\(marker): inline routing loop; \(setupARC) non-loop ARC calls")
        }
    }
}

@main
private enum RouteIRCheck {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Diagnostic(description: "expected one IR path") }
            let path = CommandLine.arguments[1]
            try checkRoutes(in: String(contentsOfFile: path, encoding: .utf8))
        } catch {
            FileHandle.standardError.write(Data("route codegen failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
