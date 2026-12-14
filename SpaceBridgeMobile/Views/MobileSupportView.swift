import StoreKit
import SwiftUI

/// Optional tips on iPhone/iPad. App Store rules require tips to use in-app purchase, so these are
/// consumable products. Create them in App Store Connect with these IDs (prices are set there).
enum TipProducts {
    static let ids = [
        "com.geniusbridge.spacebridge.tip.coffee",
        "com.geniusbridge.spacebridge.tip.lunch",
        "com.geniusbridge.spacebridge.tip.big",
    ]
}

struct MobileSupportView: View {
    @State private var thanked = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(LinearGradient(colors: [.pink, .red], startPoint: .top, endPoint: .bottom))
                    .symbolEffect(.bounce, value: thanked)
                    .shadow(color: .pink.opacity(0.4), radius: 14)
                    .appearAnimation(0)
                Text("Support the Developer").font(.title.weight(.bold)).appearAnimation(1)
                Text("SpaceBridge is free, with no ads and no tracking. If it helped you free up space, a tip keeps it improving.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).appearAnimation(2)

                VStack(spacing: 10) {
                    ForEach(Array(TipProducts.ids.enumerated()), id: \.element) { index, id in
                        ProductView(id: id)
                            .productViewStyle(.compact)
                            .padding(12)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
                            .appearAnimation(index + 3)
                    }
                }
                .onInAppPurchaseCompletion { _, result in
                    if case .success(.success(let verification)) = result, case .verified(let transaction) = verification {
                        await transaction.finish()
                        thanked.toggle()
                    }
                }

                if thanked {
                    Label("Thank you so much! ❤️", systemImage: "sparkles")
                        .font(.headline).foregroundStyle(.pink)
                        .transition(.scale.combined(with: .opacity))
                }
                Text("Tips are optional and don't unlock anything. Payment is handled by Apple.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .animation(Motion.bouncy, value: thanked)
        }
        .navigationTitle("Support")
    }
}
