import Foundation

/// ESC/POS commands that define or erase stored images. Once a printer has their first byte
/// it waits for the rest: a stop in the middle leaves it reading the next commands as image
/// data, or storing a broken image. The app's write paths send any write that holds one as a
/// frame (``WriteOptions/frame``), however the bytes entered the app (a button, a file, the
/// editor, the console or a timed send).
public enum NVDefinition {
    /// `GS ( L` and `GS 8 L` functions (with m = 48) that delete or define NV graphics (65–68)
    /// or define download graphics (83, 84).
    static let functions: Set<UInt8> = [0x41, 0x42, 0x43, 0x44, 0x53, 0x54]

    /// Whether `data` holds, anywhere, `FS q` (define NV bit images, which also erases the
    /// ones stored), or the complete header of a `GS ( L` or `GS 8 L` definition or erasure.
    /// Image data that happens to contain these bytes is also reported: such a write is only
    /// shielded from cancellation, never changed.
    public static func found(in data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return false }
        for i in 0..<(bytes.count - 1) {
            if bytes[i] == 0x1C, bytes[i + 1] == 0x71 { return true }
            guard bytes[i] == 0x1D, i + 2 < bytes.count, bytes[i + 2] == 0x4C else { continue }
            // GS ( L pL pH m fn
            if bytes[i + 1] == 0x28, i + 6 < bytes.count, bytes[i + 5] == 0x30, functions.contains(bytes[i + 6]) {
                return true
            }
            // GS 8 L p1 p2 p3 p4 m fn
            if bytes[i + 1] == 0x38, i + 8 < bytes.count, bytes[i + 7] == 0x30, functions.contains(bytes[i + 8]) {
                return true
            }
        }
        return false
    }
}
