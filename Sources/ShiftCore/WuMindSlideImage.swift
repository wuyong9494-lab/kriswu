import Foundation

/// Embedded camera views and logos are JPEG/PNG. Read only the dimensions needed
/// for DrawingML, without decoding the bitmap a second time for every slide.
enum WuMindSlideImage {
    static func aspect(_ data: Data) -> Double? {
        func ratio(_ w: Int, _ h: Int) -> Double? {
            guard w > 0, h > 0 else { return nil }
            return Double(w) / Double(h)
        }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Double? in
            func u16(_ i: Int) -> Int { (Int(raw[i]) << 8) | Int(raw[i+1]) }
            if raw.count >= 24, raw.starts(with: [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]) {
                return ratio((u16(16) << 16) | u16(18), (u16(20) << 16) | u16(22))
            }
            guard raw.starts(with: [0xff,0xd8]) else { return nil }
            var i = 2
            while i < raw.count, raw[i] == 0xff {
                while i < raw.count, raw[i] == 0xff { i += 1 }
                guard i + 3 <= raw.count else { return nil }
                let marker = raw[i]
                if marker == 0xda || marker == 0xd9 { return nil }
                i += 1
                if marker == 1 || (0xd0...0xd7).contains(marker) { continue }
                let length = u16(i)
                guard length >= 2, length <= raw.count - i else { return nil }
                switch marker {
                case 0xc0...0xc3, 0xc5...0xc7, 0xc9...0xcb, 0xcd...0xcf:
                    guard length >= 8 else { return nil }
                    return ratio(u16(i+5), u16(i+3))
                default: i += length
                }
            }
            return nil
        }
    }

    static func fitted(_ aspect: Double?, in frame: CGRect) -> CGRect {
        guard let aspect, aspect > 0, aspect.isFinite, frame.width > 0, frame.height > 0 else { return frame }
        let width = min(frame.width, frame.height * CGFloat(aspect))
        let height = min(frame.height, frame.width / CGFloat(aspect))
        return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }
}
