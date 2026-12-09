import CoreGraphics
import Foundation
import ImageIO
import UIKit
import Vision

enum LocalScreenOCR {
    static func recognize(jpegData: Data) throws -> [OCRLine] {
        guard let source = CGImageSourceCreateWithData(jpegData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw OCRFailure.invalidImage
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]

        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try handler.perform([request])
        return (request.results ?? [])
            .compactMap { observation -> OCRLine? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let bounds = observation.boundingBox
                return OCRLine(
                    text: candidate.string,
                    confidence: Double(candidate.confidence),
                    position: OCRScreenPosition(visionBoundingBox: bounds)
                )
            }
            .prefix(256)
            .map { $0 }
    }

    /// An ephemeral high-contrast fixture used only by the simulator CI test.
    /// It is rendered and consumed in memory; it is never added to the app bundle or filesystem.
    static func makeInMemoryTestJPEG() throws -> Data {
        let size = CGSize(width: 1_200, height: 280)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 92, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            ("LOCAL OCR OK" as NSString).draw(
                at: CGPoint(x: 44, y: 28),
                withAttributes: attributes
            )
        }
        guard let jpegData = image.jpegData(compressionQuality: 0.9) else {
            throw OCRFailure.fixtureEncodingFailed
        }
        return jpegData
    }
}

struct OCRLine {
    let text: String
    let confidence: Double
    let position: OCRScreenPosition

    var bridgeValue: [String: Any] {
        [
            "text": text,
            "confidence": confidence,
            "position": position.bridgeValue
        ]
    }
}

struct OCRScreenPosition {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    /// Vision rectangles use a lower-left origin; the Python screen API uses the full frame's top-left.
    init(visionBoundingBox bounds: CGRect) {
        x = Double(bounds.minX)
        y = Double(1 - bounds.maxY)
        width = Double(bounds.width)
        height = Double(bounds.height)
    }

    var bridgeValue: [String: Double] {
        ["x": x, "y": y, "width": width, "height": height]
    }
}

private enum OCRFailure: LocalizedError {
    case invalidImage
    case fixtureEncodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "The in-memory screen frame is not a readable JPEG image."
        case .fixtureEncodingFailed:
            return "The in-memory Vision OCR test fixture could not be created."
        }
    }
}
