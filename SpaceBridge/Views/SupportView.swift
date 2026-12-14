import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Where tips go. Fill these in with your own details — empty values are hidden in the app.
/// (Opening a link or scanning the QR happens in your browser or phone; SpaceBridge itself
/// still makes no network connections.)
enum SupportConfiguration {
    /// Your UPI ID, e.g. "yourname@okaxis". Shown as a QR code for GPay / PhonePe / Paytm.
    static let upiID = ""
    static let payeeName = "Genius Bridge Technologies"
    /// e.g. "https://buymeacoffee.com/yourname"
    static let buyMeACoffeeURL = ""
    /// e.g. "https://paypal.me/yourname"
    static let payPalURL = ""

    static let upiAmounts = [49, 99, 199, 499]

    static var isConfigured: Bool { !upiID.isEmpty || !buyMeACoffeeURL.isEmpty || !payPalURL.isEmpty }

    static func upiLink(amount: Int) -> String {
        var components = URLComponents()
        components.scheme = "upi"
        components.host = "pay"
        components.queryItems = [
            URLQueryItem(name: "pa", value: upiID),
            URLQueryItem(name: "pn", value: payeeName),
            URLQueryItem(name: "am", value: String(amount)),
            URLQueryItem(name: "cu", value: "INR"),
            URLQueryItem(name: "tn", value: "SpaceBridge tip"),
        ]
        return components.string ?? ""
    }
}

/// Optional "buy the developer a coffee". Unlocks nothing — every feature stays free.
struct SupportView: View {
    @State private var amount = 99
    @State private var beat = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(LinearGradient(colors: [.pink, .red], startPoint: .top, endPoint: .bottom))
                        .symbolEffect(.bounce, value: beat)
                        .shadow(color: .pink.opacity(0.45), radius: 14)
                        .onTapGesture { beat.toggle() }
                    Text("Support the Developer").font(.title.weight(.bold))
                    Text("SpaceBridge is free, with no ads and no tracking. If it saved you time or space, a small tip helps keep it improving.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
                }
                .appearAnimation(0)

                if !SupportConfiguration.isConfigured {
                    Label("Tip options aren't set up in this build yet.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }

                if !SupportConfiguration.upiID.isEmpty {
                    SectionCard("Pay with UPI (India)", systemImage: "indianrupeesign.circle") {
                        HStack(alignment: .top, spacing: 20) {
                            QRCodeView(text: SupportConfiguration.upiLink(amount: amount))
                                .frame(width: 170, height: 170)
                                .id(amount)
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Scan with GPay, PhonePe, Paytm or any UPI app.").foregroundStyle(.secondary)
                                Picker("Amount", selection: $amount) {
                                    ForEach(SupportConfiguration.upiAmounts, id: \.self) { Text("₹\($0)").tag($0) }
                                }
                                .pickerStyle(.segmented).labelsHidden()
                                HStack {
                                    Text("UPI ID: \(SupportConfiguration.upiID)").font(.callout.monospaced()).textSelection(.enabled)
                                    Button { FinderActions.copyPaths([SupportConfiguration.upiID]) } label: { Image(systemName: "doc.on.doc") }
                                        .buttonStyle(.borderless).help("Copy UPI ID")
                                }
                            }
                        }
                        .animation(Motion.spring, value: amount)
                    }
                    .appearAnimation(1)
                }

                if !SupportConfiguration.buyMeACoffeeURL.isEmpty || !SupportConfiguration.payPalURL.isEmpty {
                    SectionCard("International", systemImage: "globe") {
                        HStack(spacing: 12) {
                            if let url = URL(string: SupportConfiguration.buyMeACoffeeURL), !SupportConfiguration.buyMeACoffeeURL.isEmpty {
                                Button { NSWorkspace.shared.open(url) } label: {
                                    Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
                            }
                            if let url = URL(string: SupportConfiguration.payPalURL), !SupportConfiguration.payPalURL.isEmpty {
                                Button { NSWorkspace.shared.open(url) } label: {
                                    Label("PayPal", systemImage: "creditcard.fill").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent).tint(.blue).controlSize(.large)
                            }
                        }
                        Text("Opens in your browser.").font(.caption).foregroundStyle(.secondary)
                    }
                    .appearAnimation(2)
                }

                Text("Tips are completely optional and don't unlock anything. Thank you! ❤️")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Support")
    }
}

/// Renders text as a crisp QR code using Core Image (generated locally).
struct QRCodeView: View {
    var text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .padding(10)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
        } else {
            RoundedRectangle(cornerRadius: 12).fill(.quaternary)
        }
    }

    static func render(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
