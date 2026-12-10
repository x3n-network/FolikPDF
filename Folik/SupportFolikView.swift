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
                    TipArtwork.icon(.small, size: 32)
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

            if let tier = store.notice?.thankedTier {
                TipThankYouView(tier: tier, reduceMotion: reduceMotion, done: store.clearNotice)
                    .transition(.opacity)
            } else {
                offers.transition(.opacity)
            }
        }
        .foregroundStyle(FolikTheme.ink)
        .padding(.vertical, 10)
        .animation(.easeInOut(duration: reduceMotion ? 0.18 : 0.24), value: store.notice?.thankedTier)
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
            TipArtwork.icon(tier, size: min(iconBase + 10, 46))
                .opacity(isPurchasing ? 0 : 1)
            if isPurchasing { ProgressView() }
        }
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

    var artwork: ImageResource {
        switch self {
        case .small: .tipHeart
        case .medium: .tipCoffee
        case .large: .tipSparkles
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
    static func icon(_ tier: TipTier, size: CGFloat) -> some View {
        Image(tier.artwork)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityIdentifier("settings.tip.art.\(tier.rawValue)")
            .accessibilityHidden(true)
    }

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
    let tier: TipTier
    let reduceMotion: Bool
    let done: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            TipCelebration(tier: tier, reduceMotion: reduceMotion)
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
        }
    }
}

private struct TipCelebration: View {
    let tier: TipTier
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var appearance
    @State private var start: Date?
    @State private var settled = false
    @ScaledMetric(relativeTo: .title3) private var iconSize = 66.0
    private static let duration = 2.2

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
                frame(at: Self.duration)
            } else if let freeze {
                frame(at: freeze * Self.duration)
            } else if let start {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                    frame(at: min(Self.duration, max(0, context.date.timeIntervalSince(start))))
                }
            } else {
                frame(at: 0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(112, min(iconSize, 92) + 24))
        .clipped()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task(id: reduceMotion) {
            guard !reduceMotion, !settled, freeze == nil else { return }
            start = .now
            do {
                try await Task.sleep(for: .seconds(Self.duration))
                settled = true
                start = nil
            } catch {
                // SwiftUI cancels the clock when the card disappears or motion is disabled.
            }
        }
    }

    private var blue: Color {
        appearance == .dark ? Color(red: 0.44, green: 0.66, blue: 1) : FolikTheme.cobalt
    }

    private func frame(at time: Double) -> some View {
        let energy = pow(max(0, 1 - time / Self.duration), 2) * min(time / 0.16, 1)
        let scale = time < 0.9 ? 1 - 0.58 * exp(-5.8 * time) * cos(13 * time) : 1
        return ZStack {
            Circle()
                .fill(.radialGradient(colors: [blue.opacity(0.13 + 0.19 * energy), .clear],
                                      center: .center, startRadius: 6, endRadius: 54))
                .frame(width: 108, height: 108)
            if time < Self.duration {
                ring(at: time, delay: 0.06, lifetime: 0.91, strength: 0.54)
                ring(at: time, delay: 0.31, lifetime: 1.01, strength: 0.33)
                Canvas { context, size in
                    drawParticles(in: context, size: size, time: time)
                }
                .accessibilityIdentifier("settings.tip.particles")
            }
            TipArtwork.icon(tier, size: min(iconSize, 92))
                .scaleEffect(scale)
                .opacity(min(1, 0.35 + time * 5))
        }
    }

    private func ring(at time: Double, delay: Double, lifetime: Double, strength: Double) -> some View {
        let progress = (time - delay) / lifetime
        let p = min(1, max(0, progress))
        return Circle()
            .strokeBorder(blue, lineWidth: 1.25)
            .frame(width: 56, height: 56)
            .scaleEffect(0.62 + 1.32 * (1 - pow(1 - p, 2)))
            .opacity(progress > 0 ? strength * min(p * 9, 1) * pow(1 - p, 1.4) : 0)
    }

    private func drawParticles(in context: GraphicsContext, size: CGSize, time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let warm = appearance == .dark ? Color(red: 1, green: 0.78, blue: 0.43) : Color(red: 0.77, green: 0.41, blue: 0.09)
        let colors: [Color] = [blue, FolikTheme.cobalt, Color(red: 0.31, green: 0.67, blue: 0.92), warm]
        // Back, middle, and front planes. The fixed spread also makes frozen frames reproducible.
        for layer in 0..<3 {
            let lifetime = 1.32 + Double(layer) * 0.28
            for index in 0..<14 {
                let delay = 0.05 + Double(layer) * 0.09 + Double(index % 4) * 0.025
                let p = (time - delay) / lifetime
                guard p > 0, p < 1 else { continue }
                let angle = Double(index) * (.pi / 7) + Double(layer) * 0.41
                let reach = min(size.width * 0.36, CGFloat(46 + layer * 13 + (index * 7) % 22))
                let radius = 23 + reach * (1 - pow(1 - p, 2.3))
                let x = center.x + cos(angle) * radius
                let y = center.y + sin(angle) * radius * 0.44 + 13 * p * p - 6 * p
                var particle = context
                particle.translateBy(x: x, y: y)
                particle.rotate(by: .radians(angle * 0.2 + p * (index.isMultiple(of: 2) ? 1 : -1)))
                particle.opacity = (0.47 + 0.22 * Double(layer)) * min(p * 12, 1) * pow(1 - p, 0.85)
                if layer == 0 { particle.addFilter(.blur(radius: 0.65)) }
                let r = CGFloat(2 + layer) + CGFloat(index % 3) * 0.5
                particle.fill(particleShape(index % 3, radius: r), with: .color(colors[(index + layer) % colors.count]))
            }
        }
    }

    private func particleShape(_ kind: Int, radius r: CGFloat) -> Path {
        switch kind {
        case 0:
            return Path { path in
                path.move(to: CGPoint(x: 0, y: r))
                path.addCurve(to: CGPoint(x: 0, y: -r * 0.5), control1: CGPoint(x: -2 * r, y: -0.2 * r), control2: CGPoint(x: -0.8 * r, y: -1.6 * r))
                path.addCurve(to: CGPoint(x: 0, y: r), control1: CGPoint(x: 0.8 * r, y: -1.6 * r), control2: CGPoint(x: 2 * r, y: -0.2 * r))
                path.closeSubpath()
            }
        case 1:
            return Path { path in
                for index in 0..<8 {
                    let angle = Double(index) * .pi / 4
                    let distance = index.isMultiple(of: 2) ? r * 1.3 : r * 0.37
                    let point = CGPoint(x: cos(angle) * distance, y: sin(angle) * distance)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
            }
        default:
            return Path(ellipseIn: CGRect(x: -r * 0.6, y: -r * 0.4, width: r * 1.2, height: r * 0.8))
        }
    }
}
