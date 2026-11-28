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

struct Diagnostic: Error, CustomStringConvertible { let description: String }

func matches(_ pattern: String, _ text: String) throws -> [[String]] {
    let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines, .dotMatchesLineSeparators])
    let source = text as NSString
    return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
        (0 ..< match.numberOfRanges).map {
            let range = match.range(at: $0)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
    }
}

let irSymbol = #"("[^"\n]+"|[^\s(]+)"#

func functionBodies(in ir: String) throws -> [String: String] {
    let definitions = try matches(#"^define [^\n]*@"# + irSymbol + #"\([^\n]*\)[^\n]*\{\n(.*?)^\}"#, ir)
    return Dictionary(uniqueKeysWithValues: definitions.map { ($0[1], $0[2]) })
}

func loopBlocks(in body: String) throws -> [String: String] {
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
    let edges = try blocks.mapValues { text in
        try matches(#"label %("[^"]+"|[-\w.$]+)"#, text).map {
            $0[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
    }
    for successors in edges.values where successors.contains(where: { blocks[$0] == nil }) {
        throw Diagnostic(description: "unrecognised CFG label: \(successors)")
    }

    // A block is in a loop if any successor leads back to it, irrespective of
    // block ordering or whether LLVM gave it a recognisable loop label.
    return blocks.filter { label, _ in
        var pending = edges[label] ?? []
        var seen = Set<String>()
        while let node = pending.popLast() {
            if node == label {
                return true
            }
            if seen.insert(node).inserted {
                pending += edges[node] ?? []
            }
        }
        return false
    }
}
