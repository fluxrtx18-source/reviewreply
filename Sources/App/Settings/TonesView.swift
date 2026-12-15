import SwiftUI
import SwiftData

struct TonesView: View {
    let snapshotDirectory: URL?
    @Environment(\.modelContext) private var context
    @Query(sort: \ToneConfig.sortOrder) private var tones: [ToneConfig]
    @State private var editing: ToneConfig?
    @State private var adding = false
    @State private var pendingDelete: ToneConfig?
    @State private var showCapAlert = false
    @State private var saveFailed = false
    @State private var snapshotFailed = false

    private var enabledCount: Int { tones.filter(\.isEnabled).count }

    var body: some View {
        List {
            ForEach(tones) { tone in
                HStack {
                    Button { editing = tone } label: {
                        HStack {
                            Text(tone.emoji)
                            Text(tone.name).font(Theme.headline()).foregroundStyle(Theme.text)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: Theme.minTapHeight)
                    }
                    Toggle("Enabled", isOn: Binding(get: { tone.isEnabled }, set: { setEnabled(tone, $0) }))
                        .labelsHidden()
                }
                .swipeActions { Button("Delete", role: .destructive) { pendingDelete = tone } }
                .listRowBackground(Theme.surface)
            }
            .onMove(perform: move)
            if saveFailed {
                Label("The tones could not be saved. Try again.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning)
            }
            if snapshotFailed {
                VStack(alignment: .leading) {
                    Label("The Share extension could not get your latest tones.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Retry") { publish() }.frame(minHeight: Theme.minTapHeight)
                }
            }
            if tones.isEmpty { Text("No tones yet. Add one to write replies.").foregroundStyle(Theme.secondaryText) }
        }
        .scrollContentBackground(.hidden)
        .readableContentWidth()
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Tones")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Add Tone", systemImage: "plus") { adding = true } }
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        .sheet(isPresented: $adding) { ToneEditor(tone: nil, others: tones, enabledCount: enabledCount) { commit() } }
        .sheet(item: $editing) { t in ToneEditor(tone: t, others: tones.filter { $0.id != t.id }, enabledCount: enabledCount) { commit() } }
        .confirmationDialog("Delete this tone?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let t = pendingDelete { context.delete(t); commit() }
                pendingDelete = nil
            }
        }
        .alert("At most \(ToneValidation.maxEnabledTones) tones can be enabled.", isPresented: $showCapAlert) {}
    }

    private func setEnabled(_ tone: ToneConfig, _ on: Bool) {
        if on && enabledCount >= ToneValidation.maxEnabledTones { showCapAlert = true; return }
        tone.isEnabled = on
        commit()
    }

    private func move(from: IndexSet, to: Int) {
        var order = tones
        order.move(fromOffsets: from, toOffset: to)
        for (i, t) in order.enumerated() { t.sortOrder = i }
        commit()
    }

    /// Saves, then publishes tones.json. A failed save is rolled back and reported; a failed publish gets a retry.
    @discardableResult
    private func commit() -> Bool {
        do { try context.save() }
        catch { context.rollback(); saveFailed = true; return false }
        saveFailed = false
        publish()
        return true
    }

    private func publish() {
        guard let dir = snapshotDirectory else { return }
        do { try DataStore.writeTonesSnapshot(context.container, to: dir); snapshotFailed = false }
        catch { snapshotFailed = true }
    }
}

struct ToneEditor: View {
    let tone: ToneConfig?
    let others: [ToneConfig]
    let enabledCount: Int
    let onSave: () -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var name: String
    @State private var instruction: String
    @State private var emoji: String
    @State private var saveFailed = false

    init(tone: ToneConfig?, others: [ToneConfig], enabledCount: Int, onSave: @escaping () -> Bool) {
        self.tone = tone
        self.others = others
        self.enabledCount = enabledCount
        self.onSave = onSave
        _name = State(initialValue: tone?.name ?? "")
        _instruction = State(initialValue: tone?.instruction ?? "")
        _emoji = State(initialValue: tone?.emoji ?? "✍️")
    }

    private var issues: [ToneValidation.Issue] {
        ToneValidation.validate(name: name, instruction: instruction, emoji: emoji, existingNames: others.map(\.name))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name)
                    error(.nameEmpty, "Enter a name.")
                    error(.nameTooLong, "Use at most \(ToneValidation.maxNameLength) characters.")
                    error(.nameTaken, "Another tone already has this name.")
                }
                Section("Emoji") {
                    TextField("Emoji", text: $emoji).onChange(of: emoji) { _, v in if v.count > 1 { emoji = String(v.suffix(1)) } }
                    error(.emojiInvalid, "Use exactly one emoji.")
                }
                Section("Instruction") {
                    TextField("How should replies sound?", text: $instruction, axis: .vertical).lineLimit(3...8)
                    Text("\(instruction.count) / \(ToneValidation.maxInstructionLength)").font(.footnote).foregroundStyle(Theme.secondaryText)
                        .accessibilityLabel("\(instruction.count) of \(ToneValidation.maxInstructionLength) characters")
                    error(.instructionEmpty, "Enter an instruction.")
                    error(.instructionTooLong, "Use at most \(ToneValidation.maxInstructionLength) characters.")
                }
                if saveFailed {
                    Text("The tones could not be saved. Try again.").font(.footnote).foregroundStyle(Theme.warning)
                }
            }
            .navigationTitle(tone == nil ? "New Tone" : "Edit Tone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!issues.isEmpty) }
            }
        }
    }

    @ViewBuilder private func error(_ issue: ToneValidation.Issue, _ text: LocalizedStringKey) -> some View {
        if issues.contains(issue) { Text(text).font(.footnote).foregroundStyle(Theme.warning) }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let i = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if let tone {
            tone.name = n; tone.instruction = i; tone.emoji = emoji
        } else {
            let next = (others.map(\.sortOrder).max() ?? -1) + 1
            // A new tone starts disabled when five are already enabled.
            let t = ToneConfig(name: n, instruction: i, emoji: emoji, sortOrder: next)
            t.isEnabled = enabledCount < ToneValidation.maxEnabledTones
            context.insert(t)
        }
        // Stay open when the save failed (the parent already rolled the context back).
        if onSave() { dismiss() } else { saveFailed = true }
    }
}
