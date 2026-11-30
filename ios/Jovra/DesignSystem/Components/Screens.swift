import SwiftUI

/// The standard tab screen: brand lockup row, large display title, grey subtitle, then content,
/// on the appearance-aware background.
struct JovraScreen<Accessory: View, Content: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        // Give scrolling content a real clipped viewport below the status bar. An opaque
        // backdrop over an edge-to-edge ScrollView still leaves partially painted labels there.
        GeometryReader { proxy in
            page
                .clipped()
                .padding(.top, proxy.safeAreaInsets.top)
                .ignoresSafeArea(.container, edges: .top)
        }
        .background(Color.jovra(.background).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var page: some View {
        ScrollView {
            ReadableColumn {
                VStack(alignment: .leading, spacing: Space.x3) {
                    HStack(alignment: .center) {
                        JovraLockup(height: 40)
                        Spacer(minLength: Space.x2)
                        accessory
                    }
                    VStack(alignment: .leading, spacing: Space.half) {
                        Text(title)
                            .jovraDisplayTitle()
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("screen.title")
                        if let subtitle {
                            Text(subtitle)
                                .font(.jovraSubtitle)
                                .foregroundStyle(.jovra(.textSecondary))
                        }
                    }
                    content
                }
                .padding(.horizontal, Space.screenMargin)
                .padding(.top, Space.x1)
                .padding(.bottom, Space.x4)
            }
        }
        .scrollIndicators(.hidden)
    }
}

extension JovraScreen where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, accessory: { EmptyView() }, content: content)
    }
}

/// The obvious "not built yet" state, so placeholder screens are never mistaken for features.
struct ComingLaterCard: View {
    var symbol: String
    var title = String(localized: "Coming in a later ticket", table: "DesignSystem.Components")
    var message: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            // Decorative and inside a fixed 52 pt disc, so it keeps a fixed size at every text size.
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.jovra(.onAccent))
                .frame(width: 52, height: 52)
                .background(Color.jovra(.accent), in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.jovraHeadline)
                .foregroundStyle(.jovra(.textPrimary))
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.jovraBody)
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            Label(String(localized: "Placeholder screen", table: "DesignSystem.Components"), systemImage: "hammer")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .jovraCard(padding: Space.x3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("placeholder.comingLater")
    }
}
