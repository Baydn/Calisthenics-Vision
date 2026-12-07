//
//  RootView.swift
//  Calisthenics Vision
//
//  Tab shell — Coach, Train, You.
//
//  Shaped after Strava, which consolidated its old Profile and Training tabs
//  into a single "You" for exactly the reason we need it: everything about
//  *your* training belongs in one place, which leaves the bar room to grow.
//  Training sits in the centre because it's the one thing you open the app to
//  do — but it's a tab like the others, not a shutter. The shutter lives on
//  the screen it belongs to; duplicating it here made the bar look like it
//  would start recording, which it doesn't.
//
//  Strava runs five (Home, Maps, Record, Groups, You). Three is the right
//  starting point here — a tab for a feature that doesn't exist yet is worse
//  than a gap — and the bar is built so a fourth and fifth can slot either
//  side of Train when there's something real to put in them. Home (the feed)
//  is out until accounts exist; everyone in it was invented. Coach took its
//  slot because it's real today.
//
//  The bar is custom rather than a system `TabView` so it stays legible over
//  the full-bleed camera preview. On iOS 26 it's a floating Liquid Glass
//  capsule; older systems get the same shape in a material, so the layout
//  never changes shape underneath the screens that reserve room for it.
//
//  The capture stack lives here, above the tab switch — see CaptureStack for
//  why owning it inside the Train screen crashed.
//

import SwiftData
import SwiftUI

enum AppTab: String, CaseIterable, Hashable {
    case coach, train, you

    var title: String {
        switch self {
        case .coach: "Coach"
        case .train: "Train"
        case .you:   "You"
        }
    }

    var symbolName: String {
        switch self {
        case .coach: "bubble.left.and.text.bubble.right.fill"
        case .train: "smallcircle.filled.circle"
        case .you:   "person.fill"
        }
    }
}

struct RootView: View {
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var selectedTab: AppTab = .train
    /// Built once for the life of the app, never per-screen.
    @State private var capture = CaptureStack()
    /// Above the tab switch for the same reason: a chat that empties every
    /// time you look at your history isn't a chat.
    @State private var coach = CoachConversation()

    var body: some View {
        Group {
            if hasCompletedOnboarding {
                mainInterface
            } else {
                // Onboarding finishes with a real set, so it needs the same
                // capture stack the Train tab uses.
                OnboardingView()
            }
        }
        .environment(capture)
    }

    private var mainInterface: some View {
        ZStack(alignment: .bottom) {
            Theme.Color.background.ignoresSafeArea()

            Group {
                switch selectedTab {
                case .coach: CoachView(conversation: coach)
                case .train: TrainIdleView()
                case .you:   YouView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            // Sits low, the way Instagram and Strava do.
            //
            // `ignoresSafeArea` has to go on the *container*, not the bar:
            // the bar is positioned by the ZStack's bottom alignment, and the
            // ZStack's frame is what the safe area shrinks. Putting it on the
            // bar let the bar draw into the inset while still being laid out
            // above it, which is why nothing moved.
            AppTabBar(selection: $selectedTab)
                .padding(.bottom, 12)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .preferredColorScheme(.dark)
    }
}

struct AppTabBar: View {
    @Binding var selection: AppTab
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                item(tab)
            }
        }
        .padding(4)
        .tabBarSurface()
    }

    private func item(_ tab: AppTab) -> some View {
        let isActive = tab == selection
        return VStack(spacing: 4) {
            Image(systemName: tab.symbolName)
                .font(.system(size: 19, weight: isActive ? .semibold : .regular))
            Text(tab.title)
                .font(isActive ? Theme.Font.tabLabelActive() : Theme.Font.tabLabel())
        }
        .foregroundStyle(isActive ? Theme.Color.primaryText : Theme.Color.secondaryText)
        .frame(width: 92, height: 50)
        .background {
            if isActive {
                Capsule()
                    .fill(Theme.Color.primaryText.opacity(0.14))
                    .matchedGeometryEffect(id: "tabPill", in: pill)
            }
        }
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(Theme.Motion.selection) { selection = tab }
        }
    }
}

private extension View {
    /// Liquid Glass where the system has it, a material capsule where it
    /// doesn't. Same size and shape either way, so nothing else has to care.
    @ViewBuilder
    func tabBarSurface() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self
                .background(.ultraThinMaterial, in: .capsule)
                .overlay {
                    Capsule().strokeBorder(Theme.Color.divider.opacity(0.6), lineWidth: 1)
                }
        }
    }
}

#Preview {
    RootView()
        .environment(Entitlements())
        .modelContainer(SampleSessions.previewContainer)
}
