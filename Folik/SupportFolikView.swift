import SwiftUI
import UIKit

struct SupportFolikView: View {
    @ObservedObject var store: TipStore
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var minimumCardWidth = 86.0
    @State private var cardsVisible = false

    private var reduceMotion: Bool {
        #if DEBUG
        if TipFixture.reduceMotion { return true }
        #endif
        return systemReduceMotion
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(TipArtwork.gradient, in: Circle())
                        .accessibilityHidden(true)
                    Text("Support Folik")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("settings.tip.heading")
                }
                Text("Folik is free and always will be. If it helps you, an optional tip supports its development. Tips unlock nothing.")
                    .font(.subheadline)
                    .foregroundStyle(FolikTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.notice == .thankYou {
                TipThankYouView(reduceMotion: reduceMotion, done: store.clearNotice)
                    .transition(.opacity)
            } else {
                offers.transition(.opacity)
            }
        }
        .foregroundStyle(FolikTheme.ink)
        .padding(.vertical, 10)
        .animation(.easeInOut(duration: 0.23), value: store.notice == .thankYou)
        .task {
            store.startListening()
            if case .loading = store.availability { await store.load() }
        }
        .onDisappear { cardsVisible = false }
    }

    @ViewBuilder private var offers: some View {
        switch store.availability {
        case .loading:
            ProgressView("Loading tips…")
                .font(.subheadline)
                .frame(minHeight: 44)
        case .unavailable:
            VStack(alignment: .leading, spacing: 0) {
                Text("Tips aren't available right now.")
                    .foregroundStyle(FolikTheme.mutedInk)
                Button("Try Again") { Task { await store.load() } }
                    .accessibilityIdentifier("settings.tip.retry")
                    .buttonStyle(TipActionStyle())
            }
            .font(.subheadline)
        case .ready(let products):
            VStack(alignment: .leading, spacing: 8) {
                if typeSize.isAccessibilitySize {
                    verticalCards(products)
                } else {
                    ViewThatFits(in: .horizontal) {
                        TipCardRow(spacing: 8, minimumCardWidth: minimumCardWidth) {
                            ForEach(Array(products.enumerated()), id: \.element.id) { index, product in
                                card(product, index: index, horizontal: true)
                            }
                        }
                        verticalCards(products)
                    }
                }
                if store.notice == .pending {
                    Label("Waiting for approval", systemImage: "clock")
                        .font(.footnote)
                        .foregroundStyle(FolikTheme.mutedInk)
                } else if store.notice == .failed {
                    Text("The tip couldn’t be confirmed. Please try again later.")
                        .font(.footnote)
                        .foregroundStyle(FolikTheme.mutedInk)
                }
            }
            .onAppear { cardsVisible = true }
        }
    }

    private func verticalCards(_ products: [TipProduct]) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(products.enumerated()), id: \.element.id) { index, product in
                card(product, index: index, horizontal: false)
            }
        }
    }

    @ViewBuilder private func card(_ product: TipProduct, index: Int, horizontal: Bool) -> some View {
        if let tier = TipTier.allCases.first(where: { $0.productID == product.id }) {
            let isPurchasing = store.purchasingID == product.id
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await store.purchase(product) }
            } label: {
                TipCard(tier: tier, product: product, horizontal: horizontal, isPurchasing: isPurchasing)
            }
            .buttonStyle(TipPressStyle(reduceMotion: reduceMotion))
            .disabled(store.purchasingID != nil)
            .accessibilityLabel(Text("\(Text(tier.title)), \(product.displayPrice), optional tip"))
            .accessibilityValue(isPurchasing ? Text("Confirming purchase") : Text(product.displayName))
            .accessibilityHint("Opens the App Store purchase confirmation")
            .accessibilityIdentifier("settings.tip.\(tier.rawValue)")
            .opacity(store.purchasingID != nil && !isPurchasing ? 0.5 : 1)
            .opacity(cardsVisible || reduceMotion ? 1 : 0)
            .scaleEffect(cardsVisible || reduceMotion ? 1 : 0.96)
            .animation(reduceMotion ? nil : .spring(duration: 0.32).delay(Double(index) * 0.045), value: cardsVisible)
        }
    }
}

private struct TipCardRow: Layout {
    let spacing: CGFloat
    let minimumCardWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let gaps = CGFloat(subviews.count - 1) * spacing
        let width = proposal.width ?? (minimumCardWidth * CGFloat(subviews.count) + gaps)
        let slot = max(0, (width - gaps) / CGFloat(subviews.count))
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: slot, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let slot = (bounds.width - CGFloat(subviews.count - 1) * spacing) / CGFloat(subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (slot + spacing), y: bounds.midY),
                          anchor: .leading, proposal: ProposedViewSize(width: slot, height: bounds.height))
        }
    }
}

private struct TipCard: View {
    let tier: TipTier
    let product: TipProduct
    let horizontal: Bool
    let isPurchasing: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var iconBase = 18.0

    var body: some View {
        Group {
            if horizontal {
                VStack(spacing: 5) {
                    icon
                    labels.multilineTextAlignment(.center)
                    price
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        icon
                        Spacer(minLength: 0)
                        price
                    }
                    // Keep the full width for words at large type sizes.
                    labels
                        .lineLimit(nil)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: horizontal ? .infinity : nil)
        .background { TipArtwork.surface(contrast: contrast) }
        .contentShape(.rect(cornerRadius: 17))
    }

    private var icon: some View {
        ZStack {
            Image(systemName: tier.symbol)
                .font(.system(size: iconBase + tier.emphasis, weight: tier.weight))
                .foregroundStyle(FolikTheme.cobalt)
                .opacity(isPurchasing ? 0 : 1)
            if isPurchasing { ProgressView() }
        }
        .frame(minWidth: iconBase + 10, minHeight: iconBase + 10)
    }

    private var labels: some View {
        VStack(alignment: horizontal ? .center : .leading, spacing: 2) {
            Text(tier.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(FolikTheme.ink)
            Text(product.displayName)
                .font(.caption2)
                .foregroundStyle(FolikTheme.mutedInk)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var price: some View {
        Text(product.displayPrice)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(FolikTheme.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(FolikTheme.cobalt.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

private extension TipTier {
    var title: LocalizedStringKey {
        switch self {
        case .small: "Say thanks"
        case .medium: "Buy a coffee"
        case .large: "Big thanks"
        }
    }

    var symbol: String {
        switch self {
        case .small: "heart"
        case .medium: "cup.and.saucer.fill"
        case .large: "sparkles"
        }
    }

    var weight: Font.Weight {
        switch self {
        case .small: .medium
        case .medium: .semibold
        case .large: .bold
        }
    }

    var emphasis: CGFloat {
        switch self {
        case .small: 0
        case .medium: 3
        case .large: 6
        }
    }
}

private struct TipPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.23), value: configuration.isPressed)
    }
}

private struct TipActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

private enum TipArtwork {
    static let gradient = LinearGradient(colors: [FolikTheme.cobalt, FolikTheme.cobaltPressed],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    static func surface(contrast: ColorSchemeContrast) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17)
        return shape.fill(FolikTheme.raisedSurface)
            .overlay {
                shape.fill(.linearGradient(colors: [FolikTheme.cobalt.opacity(0.10), .clear],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(FolikTheme.separator.opacity(contrast == .increased ? 1 : 0.55),
                                   lineWidth: contrast == .increased ? 1.5 : 0.5)
            }
    }
}

private struct TipThankYouView: View {
    let reduceMotion: Bool
    let done: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            TipHeartMoment(reduceMotion: reduceMotion)
            VStack(spacing: 5) {
                Text("Thank you!")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Your support helps keep Folik free, private and independent.")
                    .font(.subheadline)
                    .foregroundStyle(FolikTheme.mutedInk)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.tip.thankYou")
            .accessibilityFocused($focused)
            Button("Done", action: done)
                .buttonStyle(TipActionStyle())
                .accessibilityIdentifier("settings.tip.done")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background { TipArtwork.surface(contrast: contrast) }
        .task {
            if UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement("Thank you for supporting Folik.").post()
                focused = true
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}

private struct TipHeartMoment: View {
    let reduceMotion: Bool
    @State private var start: Date?
    @State private var settled = false
    private let duration = 1.8

    private var freeze: Double? {
        #if DEBUG
        TipFixture.freeze
        #else
        nil
        #endif
    }

    var body: some View {
        Group {
            if reduceMotion || settled {
                heart
            } else if let freeze {
                burst(at: freeze)
            } else if let start {
                TimelineView(.animation) { context in
                    burst(at: min(1, max(0, context.date.timeIntervalSince(start) / duration)))
                }
            } else {
                burst(at: 0)
            }
        }
        .frame(height: 100)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .task(id: reduceMotion) {
            guard !reduceMotion, freeze == nil else { return }
            start = .now
            do {
                try await Task.sleep(for: .seconds(duration))
                settled = true
            } catch {}
        }
    }

    private var heart: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 47, weight: .semibold))
            .foregroundStyle(TipArtwork.gradient)
    }

    private func burst(at progress: Double) -> some View {
        let time = progress * duration
        let pulse = min(time / 0.80, 1)
        let bounce = 1 - 0.48 * exp(-9 * time) * cos(17 * time)
        return ZStack {
            if progress < 1 {
                Circle()
                    .strokeBorder(FolikTheme.cobalt, lineWidth: 1.5)
                    .frame(width: 52, height: 52)
                    .scaleEffect(0.72 + pulse * 1.02)
                    .opacity(0.42 * (1 - pulse))
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    for index in 0..<20 {
                        // A fixed spread makes every frame reproducible without storing animation state.
                        let spread: Double = Double(index) * (Double.pi / 10)
                        let angle: Double = spread + Double(index % 3) * 0.11
                        let travel: Double = 1 - pow(1 - progress, 2.4)
                        let distance: Double = Double(32 + (index * 13) % 50)
                        let radius: CGFloat = 22 + CGFloat(distance * travel)
                        let dx = CGFloat(cos(angle)) * radius
                        let dy = CGFloat(sin(angle)) * radius * 0.48
                        let point = CGPoint(x: center.x + dx, y: center.y + dy - CGFloat(12 * progress))
                        let colors: [Color] = [FolikTheme.cobalt, .pink, .yellow]
                        let color = colors[index % colors.count]
                        var particle = context
                        particle.opacity = min(1, progress * 12) * pow(1 - progress, 1.3)
                        if index % 4 < 2 {
                            let glyph = Text(Image(systemName: index % 4 == 0 ? "heart.fill" : "sparkle"))
                                .font(.system(size: CGFloat(7 + index % 5), weight: .semibold))
                                .foregroundColor(color)
                            particle.draw(glyph, at: point)
                        } else {
                            let width = CGFloat(3 + index % 4)
                            particle.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y, width: width, height: width)),
                                          with: .color(color))
                        }
                    }
                }
                .accessibilityIdentifier("settings.tip.particles")
            }
            heart.scaleEffect(bounce)
        }
    }
}
