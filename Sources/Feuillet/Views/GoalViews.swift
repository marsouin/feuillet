import SwiftUI
import FeuilletCore

/// Anneau de progression d'un objectif.
@MainActor
struct ProgressRing: View {
    let progress: Double
    let isMet: Bool
    /// Objectif « au plus » : dépasser est un échec, pas une réussite.
    var isCeiling = false
    var lineWidth: CGFloat = 2.5
    @AppStorage(Prefs.accent) private var accent = Accent.standard

    private var tint: Color {
        if isCeiling { return isMet ? Accent.color(accent) : .red }
        return isMet ? .green : Accent.color(accent)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.easeOut(duration: 0.25), value: progress)
    }
}

/// Carte d'objectif : anneau, chiffres, rythme à tenir.
@MainActor
struct GoalCard: View {
    let goal: Goal
    let stats: TextStats
    let onEdit: () -> Void

    var body: some View {
        let value = goal.value(in: stats)
        let met = goal.isMet(by: stats)

        HStack(spacing: 14) {
            ZStack {
                ProgressRing(progress: goal.progress(for: stats), isMet: met, isCeiling: goal.mode == .atMost, lineWidth: 6)
                Text("\(Int((goal.progress(for: stats) * 100).rounded())) %")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(value.formatted()) / \(goal.target.formatted()) \(goal.unit == .words ? "mots" : "signes")")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                Text(detail(met: met))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Modifier", action: onEdit)
                .buttonStyle(.link)
                .font(.caption)
        }
    }

    private func detail(met: Bool) -> String {
        if goal.mode == .atMost {
            let over = goal.value(in: stats) - goal.target
            let excess = over.formatted()
            return met ? String(localized: "Sous le plafond.") : String(localized: "\(excess) de trop.")
        }
        if met { return String(localized: "Objectif atteint.") }
        let remaining = goal.remaining(for: stats).formatted()
        var text = String(localized: "Encore \(remaining).")
        if let deadline = goal.deadline, let perDay = goal.perDay(for: stats) {
            let date = deadline.formatted(.dateTime.day().month(.abbreviated))
            if deadline < Calendar.current.startOfDay(for: Date()) {
                text += " " + String(localized: "Échéance du \(date) dépassée.")
            } else {
                let daily = perDay.formatted()
                text += " " + String(localized: "\(daily) par jour d'ici le \(date).")
            }
        }
        return text
    }
}

/// Feuille de réglage d'un objectif. `onSave(nil)` supprime l'objectif.
@MainActor
struct GoalEditor: View {
    let title: String
    let initial: Goal?
    let onSave: (Goal?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var unit: Goal.Unit
    @State private var mode: Goal.Mode
    @State private var target: Int
    @State private var hasDeadline: Bool
    @State private var deadline: Date

    init(title: String, initial: Goal?, onSave: @escaping (Goal?) -> Void) {
        self.title = title
        self.initial = initial
        self.onSave = onSave
        _unit = State(initialValue: initial?.unit ?? .words)
        _mode = State(initialValue: initial?.mode ?? .atLeast)
        _target = State(initialValue: initial?.target ?? 1000)
        _hasDeadline = State(initialValue: initial?.deadline != nil)
        _deadline = State(initialValue: initial?.deadline ?? Date().addingTimeInterval(30 * 86_400))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            Form {
                Picker("Viser", selection: $mode) {
                    Text("Au moins").tag(Goal.Mode.atLeast)
                    Text("Au plus").tag(Goal.Mode.atMost)
                }
                .pickerStyle(.segmented)

                TextField("Quantité", value: $target, format: .number)

                Picker("Unité", selection: $unit) {
                    Text("Mots").tag(Goal.Unit.words)
                    Text("Signes (espaces compris)").tag(Goal.Unit.characters)
                }

                Toggle("Échéance", isOn: $hasDeadline)
                if hasDeadline {
                    DatePicker("Pour le", selection: $deadline, displayedComponents: .date)
                }
            }

            HStack {
                if initial != nil {
                    Button("Supprimer l'objectif", role: .destructive) {
                        onSave(nil)
                        dismiss()
                    }
                }
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    onSave(Goal(unit: unit, mode: mode, target: max(1, target), deadline: hasDeadline ? deadline : nil))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
