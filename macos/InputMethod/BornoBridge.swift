import BornoFFI
import Foundation

struct BornoCandidateStamp: Equatable {
    let session: UInt64
    let activation: UInt64
    let composition: UInt64
    let settings: UInt64

    var ffi: BornoCandidateToken {
        BornoCandidateToken(session: session, activation: activation, composition: composition)
    }

    init(session: UInt64, activation: UInt64, composition: UInt64, settings: UInt64) {
        self.session = session
        self.activation = activation
        self.composition = composition
        self.settings = settings
    }

    init(_ value: BornoCandidateToken, settings: UInt64) {
        self.init(session: value.session, activation: value.activation,
                  composition: value.composition, settings: settings)
    }
}

enum BornoKey {
    case text(String), physical(UInt8, UInt8), backspace, escape, enter, finalize, reset

    fileprivate var request: (kind: UInt32, text: String) {
        switch self {
        case .text(let text): (BORNO_EVENT_TEXT, text)
        case .physical(let key, let layer):
            (BORNO_EVENT_PHYSICAL, String(decoding: [key, 48 + layer], as: UTF8.self))
        case .backspace: (BORNO_EVENT_BACKSPACE, "")
        case .escape: (BORNO_EVENT_ESCAPE, "")
        case .enter: (BORNO_EVENT_ENTER, "")
        case .finalize: (BORNO_EVENT_FINALIZE, "")
        case .reset: (BORNO_EVENT_RESET, "")
        }
    }
}

struct BornoHostEdit {
    let operation: UInt32
    let consumed: Bool
    let pending: Bool
    let revision: UInt64
    let text: String
}

/// Swift owns the opaque Rust session for exactly one native controller.
/// The owner calls only on the main thread and serializes all host callbacks.
final class BornoBridge {
    private let session: OpaquePointer

    static var abiAvailable: Bool { borno_abi_version() == BORNO_ABI_VERSION }

    init?(layout: BornoLayout = .borno) {
        guard Self.abiAvailable else { return nil }
        var raw: OpaquePointer?
        guard borno_session_create_profile(BORNO_ABI_VERSION, layout.rawValue, &raw) == BORNO_OK,
              let raw else {
            return nil
        }
        session = raw
    }

    deinit { borno_session_destroy(session) }

    func submitCandidates(to worker: OpaquePointer, stamp: BornoCandidateStamp) -> Int32 {
        borno_candidates_submit_settings(worker, session, stamp.ffi, stamp.settings)
    }

    /// A copy of just this live, eligible word; callers invoke only with opt-in.
    func choiceReading(revision: UInt64) -> String? {
        let bytes = borno_session_choice_reading(session, revision)
        guard (1...48).contains(bytes.len), let data = bytes.data else { return nil }
        return String(bytes: UnsafeBufferPointer(start: data, count: bytes.len), encoding: .ascii)
    }

    func step(_ key: BornoKey) -> BornoHostEdit? {
        let (kind, text) = key.request
        var utf8 = text
        return utf8.withUTF8 { bytes in
            var input = BornoEvent(
                abi_version: BORNO_ABI_VERSION,
                struct_size: UInt32(MemoryLayout<BornoEvent>.size),
                kind: kind,
                reserved: 0,
                text: BornoBytes(data: bytes.baseAddress, len: bytes.count)
            )
            var output = BornoEdit()
            let size = MemoryLayout<BornoEdit>.size
            let status = borno_session_step(session, &input, &output, size)
            defer { borno_edit_release(&output, size) }
            guard status == BORNO_OK, output.consumed <= 1 else { return nil }
            let rendered: String
            if output.text.len == 0 {
                rendered = ""
            } else {
                guard let pointer = output.text.data, (1...4_096).contains(output.text.len),
                      let decoded = String(bytes: UnsafeBufferPointer(start: pointer, count: output.text.len),
                                           encoding: .utf8) else { return nil }
                rendered = decoded
            }
            return BornoHostEdit(operation: output.operation, consumed: output.consumed != 0,
                                 pending: borno_session_has_input(session) != 0,
                                 revision: output.revision, text: rendered)
        }
    }
}
