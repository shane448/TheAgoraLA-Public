import SwiftUI

struct PointsProgressView: View {
    @EnvironmentObject private var pointsStore: PointsStore

    var body: some View {
        ZStack {
            AgoraBackgroundView()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    progressCard
                    levelLadder
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 36)
            }
        }
        .navigationTitle("Your Training Arc")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            AgoraTag(text: "Agora Points")

            Text(pointsStore.currentLevel.title)
                .font(.custom("IowanOldStyle-Bold", size: 42, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(AgoraTheme.ink)

            Text(pointsStore.currentLevel.description)
                .font(AgoraTheme.subtitleFont)
                .foregroundStyle(AgoraTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var progressCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(pointsStore.totalPoints)")
                            .font(.custom("AvenirNext-DemiBold", size: 46, relativeTo: .largeTitle))
                            .monospacedDigit()
                            .foregroundStyle(AgoraTheme.ink)
                        Text("TOTAL POINTS")
                            .font(AgoraTheme.tagFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(pointsStore.totalPoints) total points")

                    Spacer()

                    ZStack {
                        Circle()
                            .fill(AgoraTheme.accentGradient)
                            .frame(width: 68, height: 68)
                        Image(systemName: pointsStore.currentLevel.icon)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                    .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 10) {
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(AgoraTheme.ink.opacity(0.10))
                            Capsule()
                                .fill(AgoraTheme.accentGradient)
                                .frame(width: max(8, width * pointsStore.progressToNextLevel))
                        }
                    }
                    .frame(height: 14)
                    .animation(.easeOut(duration: 0.6), value: pointsStore.progressToNextLevel)
                    .accessibilityElement()
                    .accessibilityLabel("Progress to next level")
                    .accessibilityValue(Text(pointsStore.progressToNextLevel, format: .percent.precision(.fractionLength(0))))

                    if let nextLevel = pointsStore.nextLevel {
                        let remaining = max(nextLevel.minimumPoints - pointsStore.totalPoints, 0)
                        Text("\(remaining) points to \(nextLevel.title)")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                    } else {
                        Text("You have reached the highest level.")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                    }
                }
            }
        }
    }

    private var levelLadder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The Levels")
                .font(AgoraTheme.cardTitleFont)
                .foregroundStyle(AgoraTheme.ink)
                .accessibilityAddTraits(.isHeader)

            ForEach(PointsStore.levels) { level in
                levelRow(level)
            }
        }
    }

    private func levelRow(_ level: AgoraPointsLevel) -> some View {
        let achieved = pointsStore.totalPoints >= level.minimumPoints
        let current = pointsStore.currentLevel.id == level.id

        return AgoraCard {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(achieved ? AgoraTheme.accentGradient : LinearGradient(
                            colors: [AgoraTheme.ink.opacity(0.10), AgoraTheme.ink.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                        .frame(width: 46, height: 46)
                    Image(systemName: level.icon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(achieved ? Color.white : AgoraTheme.inkMuted)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(level.title)
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                        if current {
                            AgoraTag(text: "Current")
                        }
                    }
                    Text(level.description)
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Text("\(level.minimumPoints)")
                    .font(AgoraTheme.cardTitleFont)
                    .monospacedDigit()
                    .foregroundStyle(achieved ? AgoraTheme.accentText : AgoraTheme.inkMuted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(current ? "Current level" : achieved ? "Reached" : "\(level.minimumPoints) points needed")
        }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        PointsProgressView()
            .environmentObject(PointsStore())
    }
}
#endif
