import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import Vision
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Shared by the iPhone/iPad app and the Mac app.

// On-device photo understanding with Apple's Vision framework.
// Nothing here uses the network: images come from the local library (iCloud downloads are off),
// recognized text is used only to pick a category and is never stored or sent anywhere.

/// What a screenshot is about, decided from the text visible in it.
enum PhotoTopic: String, CaseIterable, Identifiable, Sendable {
    case payments = "Payments & Receipts"
    case documents = "IDs & Government Documents"
    case chats = "Chats & Messages"
    case shopping = "Shopping & Orders"
    case travel = "Tickets & Travel"
    case other = "Other"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .payments: return "creditcard"
        case .documents: return "person.text.rectangle"
        case .chats: return "message"
        case .shopping: return "bag"
        case .travel: return "airplane"
        case .other: return "photo"
        }
    }

    var tint: String {
        switch self {
        case .payments: return "green"
        case .documents: return "red"
        case .chats: return "blue"
        case .shopping: return "orange"
        case .travel: return "purple"
        case .other: return "gray"
        }
    }

    /// Words that point to this topic (matched case-insensitively).
    var keywords: [String] {
        switch self {
        case .payments:
            return ["upi", "paid", "payment", "transaction", "txn", "debited", "credited", "amount", "₹", "inr", "rs.",
                    "google pay", "gpay", "phonepe", "paytm", "bhim", "paypal", "venmo", "cash app", "zelle", "apple pay",
                    "receipt", "invoice", "bill", "transferred", "ref no", "utr", "bank", "a/c", "balance"]
        case .documents:
            return ["aadhaar", "aadhar", "uidai", "government of india", "govt", "income tax", "permanent account number",
                    "pan card", "passport", "republic of india", "driving licence", "driving license", "election commission",
                    "voter", "date of birth", "dob", "social security", "department of", "certificate", "nationality",
                    "gstin", "identity card", "id card", "state of", "license no", "licence no"]
        case .chats:
            return ["whatsapp", "imessage", "telegram", "typing", "last seen", "online", "delivered", "reply", "messages", "chat", "sent"]
        case .shopping:
            return ["order", "add to cart", "amazon", "flipkart", "myntra", "meesho", "shipping", "track", "out for delivery",
                    "buy now", "checkout", "price", "discount", "% off", "delivery"]
        case .travel:
            return ["boarding", "pnr", "flight", "train", "seat", "gate", "ticket", "booking", "irctc", "departure", "arrival",
                    "hotel", "check-in", "airline", "coach", "platform", "terminal"]
        case .other:
            return []
        }
    }

    /// A single one of these is enough to file a screenshot as an ID document (they're sensitive).
    static let strongDocumentWords = ["aadhaar", "aadhar", "uidai", "passport", "pan card", "permanent account number",
                                      "income tax", "driving licence", "driving license", "election commission",
                                      "social security", "government of india"]
}

enum PhotoClassifier {
    /// Chooses a topic for recognized text. Pure function — unit tested.
    static func topic(forText rawText: String) -> PhotoTopic {
        let text = rawText.lowercased()
        guard !text.isEmpty else { return .other }
        if PhotoTopic.strongDocumentWords.contains(where: { text.contains($0) }) { return .documents }
        var best: (topic: PhotoTopic, score: Int) = (.other, 0)
        for topic in PhotoTopic.allCases where topic != .other {
            let score = topic.keywords.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
            if score > best.score { best = (topic, score) }
        }
        return best.score >= 2 ? best.topic : .other
    }

    /// Loads a local copy of the image (never downloads from iCloud). Call off the main thread.
    static func loadImage(id: String, maxDimension: CGFloat) -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var result: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: maxDimension, height: maxDimension),
                                              contentMode: .aspectFit, options: options) { image, _ in
            #if canImport(UIKit)
            result = image?.cgImage
            #else
            result = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #endif
        }
        return result
    }

    static func recognizeText(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    /// Sorts screenshots into topics. Returns asset id → topic.
    static func classify(_ items: [MediaItem], progress: @escaping @Sendable (Double) -> Void) async -> [String: PhotoTopic] {
        await Task.detached(priority: .userInitiated) {
            var topics: [String: PhotoTopic] = [:]
            for (index, item) in items.enumerated() {
                if Task.isCancelled { break }
                autoreleasepool {
                    if let image = loadImage(id: item.id, maxDimension: 1400) {
                        topics[item.id] = topic(forText: recognizeText(in: image))
                    } else {
                        topics[item.id] = .other // not stored on this device (iCloud only)
                    }
                }
                if index % 10 == 0 { progress(Double(index) / Double(max(items.count, 1))) }
            }
            progress(1)
            return topics
        }.value
    }
}

/// A group of photos that appear to show the same person.
struct FaceGroup: Identifiable, Sendable {
    var id: Int
    var assetIDs: [String]
    /// Small JPEG of the first face found, for the circle thumbnail.
    var thumbnail: Data?
}

/// Groups faces on-device. Apple doesn't let other apps read the Photos "People" album, so SpaceBridge
/// detects faces with Vision and clusters them by visual similarity. Results are approximate.
enum FaceGrouper {
    /// - Parameters:
    ///   - limit: maximum number of photos to look at (newest first).
    ///   - strictness: 0 (loose, fewer bigger groups) … 1 (strict, more smaller groups).
    static func group(_ items: [MediaItem], limit: Int, strictness: Double,
                      progress: @escaping @Sendable (Double) -> Void) async -> [FaceGroup] {
        await Task.detached(priority: .userInitiated) {
            let photos = Array(items.filter { $0.kind == .photo || $0.kind == .livePhoto }.prefix(limit))
            // Feature-print distance under which two faces count as the same person.
            let threshold = Float(0.85 - 0.35 * min(max(strictness, 0), 1))
            var representatives: [VNFeaturePrintObservation] = []
            var groups: [FaceGroup] = []

            for (index, item) in photos.enumerated() {
                if Task.isCancelled { break }
                autoreleasepool {
                    guard let image = PhotoClassifier.loadImage(id: item.id, maxDimension: 900) else { return }
                    for crop in faceCrops(in: image) {
                        guard let print = featurePrint(of: crop) else { continue }
                        var bestIndex: Int?
                        var bestDistance = Float.greatestFiniteMagnitude
                        for (groupIndex, representative) in representatives.enumerated() {
                            var distance: Float = 0
                            if (try? representative.computeDistance(&distance, to: print)) != nil, distance < bestDistance {
                                bestDistance = distance
                                bestIndex = groupIndex
                            }
                        }
                        if let bestIndex, bestDistance < threshold {
                            if groups[bestIndex].assetIDs.last != item.id { groups[bestIndex].assetIDs.append(item.id) }
                        } else {
                            representatives.append(print)
                            groups.append(FaceGroup(id: groups.count, assetIDs: [item.id], thumbnail: thumbnailData(crop)))
                        }
                    }
                }
                if index % 10 == 0 { progress(Double(index) / Double(max(photos.count, 1))) }
            }
            progress(1)
            return groups.filter { $0.assetIDs.count >= 2 }.sorted { $0.assetIDs.count > $1.assetIDs.count }
        }.value
    }

    /// Face crops with some margin, ignoring tiny background faces.
    static func faceCrops(in image: CGImage) -> [CGImage] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        return (request.results ?? []).compactMap { face in
            let box = face.boundingBox
            guard box.width >= 0.06 else { return nil }
            // Vision uses normalized coordinates with the origin at the bottom-left.
            var rect = CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
            rect = rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.2)
                .intersection(CGRect(x: 0, y: 0, width: width, height: height))
            return image.cropping(to: rect.integral)
        }
    }

    static func featurePrint(of image: CGImage) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        return request.results?.first
    }

    /// 120×120 JPEG of a face crop (Core Graphics, so it works on iPhone and Mac).
    static func thumbnailData(_ image: CGImage) -> Data? {
        let side = 120
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let resized = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, resized, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
