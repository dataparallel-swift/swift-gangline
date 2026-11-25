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

private struct Diagnostic: Error, CustomStringConvertible { let description: String }

private func matches(_ pattern: String, _ text: String) throws -> [[String]] {
    let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines, .dotMatchesLineSeparators])
    let source = text as NSString
    return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
        (0 ..< match.numberOfRanges).map {
            let range = match.range(at: $0)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
    }
}

private func checkIR(_ ir: String, quiet: Bool = false) throws {
    let symbol = #"("[^"\n]+"|[^\s(]+)"#
    let definitions = try matches(#"^define [^\n]*@"# + symbol + #"\([^\n]*\)[^\n]*\{\n(.*?)^\}"#, ir)
    let functions = Dictionary(uniqueKeysWithValues: definitions.map { ($0[1], $0[2]) })
    let arcPattern = #"@swift_(?:retain|release)(?:_n)?\("#
    for marker in ["rawCodegenUpdate", "scopedCodegenUpdate", "pushCodegenUpdate",
                   "rawBitmapCodegenUpdate", "scopedBitmapCodegenUpdate", "pushBitmapCodegenUpdate"]
    {
        var pending = functions.keys.filter { $0.contains(marker) }
        guard !pending.isEmpty else { throw Diagnostic(description: "missing \(marker)") }
        var visited = Set<String>()
        var bodies: [String] = []
        var setupARC = 0
        while let name = pending.popLast() {
            guard visited.insert(name).inserted else { continue }
            let body = functions[name]!
            bodies.append(body)
            guard try matches(#"alloca|swift_allocObject|swift_slowAlloc|llvm\.mem(?:cpy|move)|call [^@\n]* %[\w.]+\("#, body).isEmpty else {
                throw Diagnostic(description: "\(marker) retained allocation, aggregate storage or indirect dispatch")
            }
            for call in try matches(#"\b(?:call|invoke)\b[^\n]*?@"# + symbol + #"\("#, body) {
                let callee = call[1]
                if callee.contains("CodegenUpdate"), functions[callee] != nil {
                    pending.append(callee)
                } else if !callee.hasPrefix("llvm."), try matches(#"^swift_(retain|release)(_n)?$"#, callee).isEmpty {
                    throw Diagnostic(description: "\(marker) retained unexpected direct call \(callee)")
                }
            }

            // Inspect CFG cycles rather than rejecting the legitimate provider
            // retain/release surrounding the complete Push drain.
            var blocks = ["entry": ""]
            var current = "entry"
            for line in body.components(separatedBy: "\n") {
                if let label = try matches(#"^("[^"]+"|[-\w.$]+):"#, line).first {
                    current = label[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    blocks[current, default: ""] += ""
                } else {
                    blocks[current, default: ""] += line + "\n"
                }
            }
            var edges: [String: [String]] = [:]
            for (label, text) in blocks {
                edges[label] = try matches(#"label %("[^"]+"|[-\w.$]+)"#, text).map {
                    $0[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                }
            }
            for successors in edges.values where successors.contains(where: { blocks[$0] == nil }) {
                throw Diagnostic(description: "\(marker) has an unrecognised CFG label: \(successors)")
            }
            for (label, text) in blocks {
                let count = try matches(arcPattern, text).count
                guard count > 0 else { continue }
                var todo = edges[label] ?? []
                var seen = Set<String>()
                while let node = todo.popLast() {
                    guard node != label else { throw Diagnostic(description: "\(marker) retained ARC in loop \(label)") }
                    if seen.insert(node).inserted {
                        todo += edges[node] ?? []
                    }
                }
                setupARC += count
            }
        }
        let combined = bodies.joined(separator: "\n")
        let locking = marker.contains("Bitmap")
            ? [#"atomicrmw or [^\n]*acquire"#, #"atomicrmw and [^\n]*release"#]
            : [#"cmpxchg [^\n]*i64 0, i64 1 acquire monotonic"#, #"store atomic i64 0, [^\n]*release"#]
        for operation in locking + ["fadd double", "store double"] {
            guard try !matches(operation, combined).isEmpty else {
                throw Diagnostic(description: "\(marker) did not expose \(operation)")
            }
        }
        if !quiet {
            print("\(marker): direct acquire/update/release; \(setupARC) non-loop ARC calls, no loop ARC or allocation")
        }
    }
}

private func selfTest() throws {
    let valid = ["rawCodegenUpdate", "scopedCodegenUpdate", "pushCodegenUpdate",
                 "rawBitmapCodegenUpdate", "scopedBitmapCodegenUpdate", "pushBitmapCodegenUpdate"].map { name in
        let acquire = name.contains("Bitmap")
            ? "%old = atomicrmw or ptr %state, i64 1 acquire, align 8"
            : "%old = cmpxchg ptr %state, i64 0, i64 1 acquire monotonic, align 8"
        let release = name.contains("Bitmap")
            ? "%cleared = atomicrmw and ptr %state, i64 -2 release, align 8"
            : "store atomic i64 0, ptr %state release, align 8"
        return """
        define void @\(name)(ptr %state, ptr %value, i1 %again) {
        entry:
          %keep = call ptr @swift_retain(ptr %state)
          br label %loop
        loop:
          \(acquire)
          %result = fadd double 1.0, 1.0
          store double %result, ptr %value
          \(release)
          br i1 %again, label %loop, label %exit
        exit:
          call void @swift_release(ptr %state)
          ret void
        }
        """
    }.joined(separator: "\n")
    try checkIR(valid, quiet: true)
    let invalid = [
        valid.replacingOccurrences(of: "%old = cmpxchg", with: "%extra = call ptr @swift_retain(ptr %state)\n  %old = cmpxchg"),
        valid.replacingOccurrences(of: "%old = cmpxchg", with: "call void @unexpected()\n  %old = cmpxchg"),
        valid.replacingOccurrences(of: "pushCodegenUpdate", with: "missingPushBody"),
        valid.replacingOccurrences(of: "store atomic i64 0", with: "store atomic i64 1"),
        valid.replacingOccurrences(of: "atomicrmw and", with: "atomicrmw or"),
    ]
    for fixture in invalid {
        var rejected = false
        do { try checkIR(fixture, quiet: true) } catch { rejected = true }
        guard rejected else { throw Diagnostic(description: "checker accepted an invalid self-test fixture") }
    }
    print("scoped lock checker self-tests passed")
}

@main
private enum SlotLockIRCheck {
    static func main() {
        do {
            guard CommandLine.arguments.count == 2 else { throw Diagnostic(description: "expected one IR path") }
            if CommandLine.arguments[1] == "--self-test" {
                try selfTest(); return
            }
            let path = CommandLine.arguments[1]
            try checkIR(String(contentsOfFile: path, encoding: .utf8))
            print("scoped lock codegen passed; IR: \(path)")
        } catch {
            FileHandle.standardError.write(Data("scoped lock codegen failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
