import SwiftUI

enum FocusAccess: Equatable {
    case checking
    case ready
    case required(title: String, detail: String, button: String?)
}

@MainActor
struct FocusDashboard: View {
    @ObservedObject var model: FocusModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("focusMinutes") private var savedMinutes = 30
    @State private var showsDuration = false

    private var minutes: Int {
        min(max(savedMinutes, FocusLength.minimum), FocusLength.maximum)
    }

    private var page: Color {
        colorScheme == .dark ? Color(red: 0.079, green: 0.09, blue: 0.13) : Color(red: 0.96, green: 0.95, blue: 0.92)
    }

    private var surface: Color {
        colorScheme == .dark ? Color(red: 0.12, green: 0.14, blue: 0.20) : .white
    }

    private var accent: Color { Color(red: 1, green: 0.72, blue: 0.51) }
    private var ink: Color { Color(red: 0.09, green: 0.13, blue: 0.22) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(accent, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(ink)
                        .accessibilityHidden(true)
                    Text("Focus Lock")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                }

                TimelineView(.periodic(from: .now, by: model.session == nil ? 60 : 1)) { context in
                    timerCard(now: context.date)
                }

                switch model.access {
                case .checking:
                    HStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text("Checking protection")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(surface, in: RoundedRectangle(cornerRadius: 16))
                case let .required(title, detail, button):
                    VStack(alignment: .leading, spacing: 8) {
                        Label(title, systemImage: "lock.shield")
                            .font(.headline)
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let button {
                            Button(button) { Task { await model.enableAccess() } }
                                .buttonStyle(.bordered)
                                .disabled(model.isBusy)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(surface, in: RoundedRectangle(cornerRadius: 16))
                case .ready:
                    EmptyView()
                }

                if model.session == nil {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Apps to block")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        AppSelectionControls(model: model)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(surface, in: RoundedRectangle(cornerRadius: 16))

                    durationCard

                    if let issue = model.selectionIssue {
                        Text(issue)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let message = model.message {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                    }

                    Button {
                        Task { await model.start(minutes: minutes) }
                    } label: {
                        HStack(spacing: 9) {
                            if model.isBusy {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "lock.fill")
                            }
                            Text("Start focus session")
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .padding(.horizontal, 12)
                        .background(accent.opacity(canStart ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(ink.opacity(canStart ? 1 : 0.58))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canStart)

                    Text("Apps unlock automatically when the timer ends. Starting a session locks in the selection and duration.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 22)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
        .background(page.ignoresSafeArea())
        .sheet(isPresented: $showsDuration) {
            DurationPicker(minutes: $savedMinutes)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.refresh()
            #if os(macOS)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await model.refresh()
            }
            #endif
        }
        #if os(iOS)
        .task(id: model.session?.id) {
            guard let session = model.session else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, session.endsAt.timeIntervalSinceNow)))
            } catch {
                return
            }
            await model.refresh()
        }
        #endif
    }

    private var canStart: Bool {
        model.access == .ready && model.hasSelection && model.selectionIssue == nil && !model.isBusy
    }

    private func timerCard(now: Date) -> some View {
        let session = model.session
        let seconds = session?.endsAt.timeIntervalSince(now) ?? Double(minutes) * 60
        let total = session.map { $0.endsAt.timeIntervalSince($0.startedAt) } ?? Double(minutes) * 60
        let fraction = total > 0 ? min(max(seconds / total, 0), 1) : 0
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(session == nil ? "Session length" : "Time remaining")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                Text(FocusLength.clock(seconds: seconds))
                    .font(.system(size: 48, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.52)
                    .accessibilityLabel(Duration.seconds(max(0, seconds)).formatted(
                        .units(allowed: [.hours, .minutes, .seconds], width: .wide)
                    ))
                if let session {
                    Text("Unlocks \(session.endsAt.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.87))
                    Text(session.selectionSummary)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            Spacer(minLength: 0)
            ZStack {
                Circle().strokeBorder(.white.opacity(0.18), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: session == nil ? "lock.open" : "lock.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(accent)
            }
            .frame(width: 76, height: 76)
            .accessibilityHidden(true)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 145, alignment: .leading)
        .foregroundStyle(.white)
        .background(
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.21, blue: 0.35), ink],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
    }

    private var durationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Duration")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Custom") { showsDuration = true }
                    .buttonStyle(.bordered)
                    .disabled(model.isBusy)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    ForEach(FocusLength.presets, id: \.self) { preset($0) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(FocusLength.presets, id: \.self) { preset($0) }
                }
            }
        }
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func preset(_ value: Int) -> some View {
        Button {
            savedMinutes = value
        } label: {
            Text(FocusLength.label(value))
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .foregroundStyle(minutes == value ? ink : .primary)
                .background(minutes == value ? accent : page, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityAddTraits(minutes == value ? .isSelected : [])
    }
}

private struct DurationPicker: View {
    @Binding var minutes: Int
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""

    private var enteredMinutes: Int? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Int(trimmed), (FocusLength.minimum...FocusLength.maximum).contains(number) else {
            return nil
        }
        return number
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Custom duration").font(.title2.bold())
            Text("Enter \(FocusLength.minimum)–\(FocusLength.maximum) minutes.")
                .foregroundStyle(.secondary)
            TextField("Minutes", text: $value)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Set duration") {
                    guard let enteredMinutes else { return }
                    minutes = enteredMinutes
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(enteredMinutes == nil)
            }
        }
        .padding(24)
        .frame(minWidth: 280, idealWidth: 340)
        .onAppear { value = String(minutes) }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}
