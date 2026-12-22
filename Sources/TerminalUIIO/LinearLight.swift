import Foundation

/// The sRGB transfer function (IEC 61966-2-1) as tables. Averaging pixels,
/// or laying one over another, is adding light, which only linear values do
/// correctly: the mean of an sRGB black and white, taken by their numbers,
/// is a grey with a fifth of white's light, not half.
enum LinearLight {
    /// Each sRGB byte's linear value, 0 to 1.
    static let fromByte: [Float] = (0...Int(UInt8.max)).map { byte in
        let encoded = Float(byte) / Float(UInt8.max)
        return encoded <= decodeThreshold ? encoded / linearSlope : pow((encoded + offset) / scale, exponent)
    }

    /// Fine enough that every byte comes back from its own linear value:
    /// near black, bytes lie 1 / (12.92 × 255) apart.
    private static let encodeSteps = 1 << 13
    private static let toByte: [UInt8] = (0...encodeSteps).map { step in
        let linear = Float(step) / Float(encodeSteps)
        let encoded = linear <= encodeThreshold ? linear * linearSlope : scale * pow(linear, 1 / exponent) - offset
        return UInt8(max(0, min(Float(UInt8.max), (encoded * Float(UInt8.max)).rounded())))
    }

    @inline(__always)
    static func byte(_ linear: Float) -> UInt8 {
        toByte[Int((min(1, max(0, linear)) * Float(encodeSteps)).rounded())]
    }

    /// How bright a pixel is, 0 to 1 (Rec. ITU-R BT.709).
    static func luminance(red: UInt8, green: UInt8, blue: UInt8) -> Float {
        0.2126 * fromByte[Int(red)] + 0.7152 * fromByte[Int(green)] + 0.0722 * fromByte[Int(blue)]
    }

    private static let decodeThreshold: Float = 0.04045
    private static let encodeThreshold: Float = 0.0031308
    private static let linearSlope: Float = 12.92
    private static let offset: Float = 0.055
    private static let scale: Float = 1.055
    private static let exponent: Float = 2.4
}
