import SwiftUI
import Charts
import FeuilletCore

@MainActor
struct InspectorView: View {
    private enum Tab: Hashable { case goals, versions }
    @State private var tab: Tab = .goals

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panneau", selection: $tab) {
                Text("Objectifs").tag(Tab.goals)
                Text("Versions").tag(Tab.versions)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)

            Divider()

            switch tab {
            case .goals: GoalsPanel()
            case .versions: VersionsPanel()
            }
        }
    }
}

// MARK: - Objectifs et statistiques

@MainActor
private struct GoalsPanel: View {
    private enum Target: Identifiable {
        case sheet(Sheet)
        case group(SheetGroup)

        var id: UUID {
            switch self {
            case .sheet(let sheet): return sheet.id
            case .group(let group): return group.id
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var editing: Target?

    var body: some View {
        let group = model.currentGroup

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let sheet = model.editingSheet {
                    section(String(localized: "Feuille")) {
                        if let goal = sheet.goal {
                            GoalCard(goal: goal, stats: model.liveStats) { editing = .sheet(sheet) }
                        } else {
                            Button("Fixer un objectif…") { editing = .sheet(sheet) }
                        }
                    }
                }

                section(group.id == LibraryStore.rootID ? String(localized: "Bibliothèque") : String(localized: "Groupe « \(group.name) »")) {
                    if let goal = group.goal {
                        GoalCard(goal: goal, stats: group.totalStats) { editing = .group(group) }
                    } else {
                        Button("Fixer un objectif…") { editing = .group(group) }
                    }
                }

                section(String(localized: "Statistiques")) {
                    StatsGrid(stats: model.editingSheet == nil ? group.totalStats : model.liveStats)
                }

                section(String(localized: "Écriture")) {
                    WritingChart(days: model.recentDays, today: model.todayWords, streak: model.streak)
                }
            }
            .padding(16)
        }
        .sheet(item: $editing) { target in
            switch target {
            case .sheet(let sheet):
                GoalEditor(title: String(localized: "Objectif pour « \(sheet.title) »"), initial: sheet.goal) { goal in
                    model.setGoal(goal, forSheet: sheet.id)
                }
            case .group(let group):
                GoalEditor(title: String(localized: "Objectif pour « \(group.name) »"), initial: group.goal) { goal in
                    model.setGoal(goal, forGroup: group)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .kerning(0.6)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct StatsGrid: View {
    let stats: TextStats

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            row("Mots", stats.words.formatted())
            row("Signes", stats.characters.formatted())
            row("Signes sans espaces", stats.charactersNoSpaces.formatted())
            row("Phrases", stats.sentences.formatted())
            row("Paragraphes", stats.paragraphs.formatted())
            row("Feuillets (1 500 signes)", stats.feuillets.formatted(.number.precision(.fractionLength(1))))
            row("Lecture", Fmt.duration(stats.readingTime))
        }
        .font(.callout)
    }

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
        }
    }
}

@MainActor
private struct WritingChart: View {
    let days: [DayCount]
    let today: Int
    let streak: Int
    @AppStorage(Prefs.accent) private var accent = Accent.standard

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.words(today))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text("aujourd'hui")
                    .foregroundStyle(.secondary)
                Spacer()
                if streak > 1 {
                    Text("\(streak) j. d'affilée")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Chart(days) { day in
                BarMark(
                    x: .value("Jour", day.day, unit: .day),
                    y: .value("Mots", max(0, day.words))
                )
                .foregroundStyle(Accent.color(accent))
                .cornerRadius(2)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
            }
            .frame(height: 110)

            Text("Mots nets des 14 derniers jours, toutes feuilles confondues.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
