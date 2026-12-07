//
//  WorkoutsView.swift
//  Calisthenics Vision
//
//  Workouts you've grouped from sets you actually recorded.
//

import SwiftData
import SwiftUI

struct WorkoutsView: View {

    @Query(sort: \Workout.createdAt, order: .reverse) private var workouts: [Workout]
    @Query private var sessions: [WorkoutSession]

    @State private var showBuilder = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button { showBuilder = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Group sets into a workout")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.Color.background)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(Theme.Color.primaryText, in: .rect(cornerRadius: Theme.Metric.cardRadius))
                }
                .buttonStyle(.plain)

                if workouts.isEmpty {
                    Text("Nothing grouped yet. Record a few sets, then tick the ones that belong together.")
                        .font(Theme.Font.body())
                        .foregroundStyle(Theme.Color.secondaryText)
                        .padding(.bottom, 6)
                } else {
                    ForEach(workouts) { workout in
                        NavigationLink(value: workout) { savedCard(workout) }
                            .buttonStyle(.plain)
                    }
                }

            }
            .padding(.horizontal, Theme.Metric.screenPadding)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $showBuilder) { WorkoutBuilderView() }
    }

    /// A workout you actually did.
    private func savedCard(_ workout: Workout) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(workout.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.Color.primaryText)
                Spacer(minLength: 8)
                Text(workout.createdAt.formatted(.dateTime.month(.abbreviated).day()).uppercased())
                    .cardLabelStyle()
            }

            Text(workout.summary(from: sessions))
                .font(.system(size: 13))
                .foregroundStyle(Theme.Color.secondaryText)

            VStack(spacing: 0) {
                ForEach(workout.sessions(from: sessions)) { session in
                    HStack(spacing: 10) {
                        DifficultyPill(level: session.movement.difficulty)
                        Text(session.movement.displayName)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.Color.primaryText)
                        Spacer(minLength: 8)
                        Text(session.result.displayValue)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
                    .frame(height: 38)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: workout.visibility.symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(workout.visibility.title.uppercased())
                    .font(Theme.Font.cardLabel())
                    .tracking(Theme.Metric.labelTracking)
                Spacer(minLength: 0)
                Text("VIEW")
                    .font(Theme.Font.cardLabel())
                    .tracking(Theme.Metric.labelTracking)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Theme.Color.secondaryText)
        }
        .padding(16)
        .background(Theme.Color.card, in: .rect(cornerRadius: Theme.Metric.cardRadius))
    }
}

#Preview {
    ZStack {
        Theme.Color.background.ignoresSafeArea()
        WorkoutsView()
    }
    .preferredColorScheme(.dark)
}
