//
// Copyright © Agulhas Labs
//

import Foundation

/// The lines of a file from its last back to its first, read in ``SubagentActivity/chunkSize`` chunks from the end, so reading a file's last lines does not read the whole file.
struct BackwardLines {
    let handle: FileHandle
    private var offset: UInt64?
    /// The bytes read but not yet handed out, which end where the last line handed out began.
    private var pending = Data()

    init(handle: FileHandle) {
        self.handle = handle
    }

    /// The next line back, without its newline, or `nil` once the file's first line has been handed out.
    mutating func next() -> Data? {
        if offset == nil {
            offset = try? handle.seekToEnd()
        }
        while true {
            if let newline = pending.lastIndex(of: 0x0A) {
                let line = pending[(newline + 1)...]
                pending = pending[..<newline]
                if line.isEmpty {
                    continue
                }
                return Data(line)
            }
            guard let remaining = offset, remaining > 0 else {
                defer { pending = Data() }
                return pending.isEmpty ? nil : Data(pending)
            }
            let size = min(UInt64(SubagentActivity.chunkSize), remaining)
            offset = remaining - size
            guard (try? handle.seek(toOffset: remaining - size)) != nil, let chunk = try? handle.read(upToCount: Int(size)) else {
                offset = 0
                pending = Data()
                return nil
            }
            pending = chunk + pending
        }
    }
}
