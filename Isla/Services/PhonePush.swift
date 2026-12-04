import AppKit
import CoreImage.CIFilterBuiltins
import Foundation

/// Sends a notification to your phone through ntfy (free, no account): install the ntfy app and
/// subscribe to your private topic. Only the topic name links the Mac and the phone, so it is
/// long and random.
enum PhonePush {
    static let server = URL(string: "https://ntfy.sh")!

    static func newTopic() -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return "isla-" + String((0..<18).map { _ in alphabet.randomElement()! })
    }

    static func topicURL(_ topic: String) -> URL { server.appending(path: topic) }

    /// Fire and forget. Errors are logged, never shown: a missed push isn't worth a popup.
    static func send(topic: String, title: String, message: String, tags: [String] = []) {
        guard isValid(topic) else { return }
        var request = URLRequest(url: topicURL(topic), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = Data(message.utf8)
        // Headers must be ASCII; ntfy accepts RFC 2047 encoded titles.
        request.setValue("=?UTF-8?B?\(Data(title.utf8).base64EncodedString())?=", forHTTPHeaderField: "Title")
        if !tags.isEmpty { request.setValue(tags.joined(separator: ","), forHTTPHeaderField: "Tags") }
        URLSession.shared.dataTask(with: request) { _, response, error in
            if let error {
                NSLog("Isla: aviso al celular falló: \(error.localizedDescription)")
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                NSLog("Isla: aviso al celular falló con HTTP \(http.statusCode)")
            }
        }.resume()
    }

    static func isValid(_ topic: String) -> Bool {
        topic.count >= 8 && topic.count <= 64 && topic.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// True when nobody is at the Mac: locked, or no keyboard/mouse for a couple of minutes.
    static func personIsAway(isLocked: Bool, idleAfter seconds: TimeInterval = 120) -> Bool {
        if isLocked { return true }
        // ~0 is kCGAnyInputEventType: keyboard, mouse or trackpad.
        guard let anyInput = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) >= seconds
    }

    /// A QR code of the topic link, to subscribe from the phone camera.
    static func qrCode(for topic: String, size: CGFloat = 132) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(topicURL(topic).absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
