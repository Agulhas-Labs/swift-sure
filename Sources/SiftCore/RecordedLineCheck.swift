//
// Copyright © Agulhas Labs
//

import Foundation

/// Whether a store row cited in a file changed since its build still stands: the line the build recorded it on must exist and write its name in code as a whole word (Docs/Design.md §2).
///
/// An edit can leave a recorded line past the file's end or put other text on it, and a row listed there anyway is a reference the tree no longer holds. Each file is read once per answer as plain text and lexed per name (``SwiftMentionLexer``, code hits only, the spelling the changed-file scan counts), never parsed. A row is checked against the declaration's names, an initializer's type name among them, and the wrapper sibling or alias it was written through; an initializer's or a type's row also against `Self`, the token the store records an init call or a type reference at inside the type, and against each typealias naming the type, looked up only for a row that would otherwise be gone; an implicit occurrence writes no name where it sits, and a name no word can spell (a subscript, an operator, `callAsFunction`) has nothing to find, so neither is ever gone.
final class RecordedLineCheck {
    private let index: IndexStore
    private var typealiases: [SymbolRow]?
    private var aliasNames: [String: [String]] = [:]
    private var files: [String: Data] = [:]
    private var unreadable: Set<String> = []
    private var codeLines: [String: [String: Set<Int>]] = [:]
    /// The absolute `path:line:column` of each row found gone, for the header's count.
    private(set) var goneSites: Set<String> = []

    init(index: IndexStore) {
        self.index = index
    }

    /// Whether `hit`, in a file changed since its build, is gone: its recorded line writes none of `names`, nor the sibling or alias it went through, in code; recorded in ``goneSites`` when it is.
    func isGone(_ hit: SemanticStore.Hit, names: Spellings) -> Bool {
        guard !hit.isImplicit else { return false }
        let spellings = (names.names + [hit.through, hit.writtenAs].compactMap(\.self)).compactMap(Self.word(of:))
        guard !spellings.isEmpty, let data = contents(of: hit.path) else { return false }
        let writes: (String) -> Bool = { self.lines(writing: $0, in: hit.path, data: data).contains(hit.line) }
        let gone = !spellings.contains(where: writes) && !(names.typeName.map { aliases(of: $0) } ?? []).contains(where: writes)
        if gone {
            goneSites.insert("\(hit.path):\(hit.line):\(hit.column)")
        }
        return gone
    }

    /// The names a row of `row` is written as: its base name, an initializer's type name beside `init`, and `Self` for an initializer or a type, with the type whose typealiases spell it too; none for a subscript or `callAsFunction`, which a use never writes.
    static func names(of row: SymbolRow, in index: IndexStore) -> Spellings {
        guard row.kind != .subscriptKind, row.baseName != "callAsFunction" else { return Spellings(names: [], typeName: nil) }
        if row.kind == .initializer, let parent = try? row.parentID.flatMap({ try index.symbol(withID: $0) }) {
            return Spellings(names: [row.baseName, parent.name, "Self"], typeName: word(of: parent.name))
        }
        return row.kind.isTypeDeclaration ? Spellings(names: [row.baseName, "Self"], typeName: word(of: row.name)) : Spellings(names: [row.baseName], typeName: nil)
    }

    /// The name of every typealias that names `type`, directly or through another of them, from the syntactic index: read once per answer, and only for a row no other spelling keeps, so a row it keeps is at worst kept as it was before any row was checked.
    private func aliases(of type: String) -> [String] {
        if let known = aliasNames[type] {
            return known
        }
        let rows = typealiases ?? ((try? index.everyTypealias()) ?? [])
        typealiases = rows
        var found: Set<String> = [type]
        var added = true
        while added {
            let reached = rows.filter { row in !found.contains(row.name) && found.contains { ExactAnswer.containsWord($0, in: row.signature) } }
            found.formUnion(reached.map(\.name))
            added = !reached.isEmpty
        }
        found.remove(type)
        aliasNames[type] = found.sorted()
        return found.sorted()
    }

    /// `name`'s last dotted component, without generic arguments, backticks or a wrapper's `$`, where what is left is a word; `nil` for an operator.
    private static func word(of name: String) -> String? {
        let last = name.split(separator: ".").last.map { String($0.prefix { $0 != "<" && $0 != "(" }) } ?? ""
        let bare = last.replacingOccurrences(of: "`", with: "").drop { $0 == "$" }
        guard let first = bare.unicodeScalars.first, first == "_" || first.properties.isAlphabetic else { return nil }
        return String(bare)
    }

    private func contents(of path: String) -> Data? {
        if let data = files[path] {
            return data
        }
        guard !unreadable.contains(path), let data = FileManager.default.contents(atPath: path) else {
            unreadable.insert(path)
            return nil
        }
        files[path] = data
        return data
    }

    private func lines(writing name: String, in path: String, data: Data) -> Set<Int> {
        if let known = codeLines[path]?[name] {
            return known
        }
        let found = Set(data.withUnsafeBytes { SwiftMentionLexer.hits(writing: [Array(name.utf8)], in: $0) }.filter { $0.place == .code }.map(\.line))
        codeLines[path, default: [:]][name] = found
        return found
    }
}

extension RecordedLineCheck {
    /// What a row is checked against: the names it is written as, and the type whose typealiases spell it too.
    struct Spellings {
        let names: [String]
        /// An initializer's type or the type itself, whose typealiases are also its spellings; `nil` for any other row.
        let typeName: String?
    }
}
