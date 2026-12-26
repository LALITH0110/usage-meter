import ServiceManagement
import SwiftUI

// The SwiftUI picker repeatedly measured its labels even while the menu was closed.
struct ProviderPicker: NSViewRepresentable {
    let providers: [Provider]
    @Binding var selection: Provider?

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: providers.map(\.name) + ["All"], trackingMode: .selectOne,
            target: context.coordinator, action: #selector(Coordinator.selectProvider)
        )
        control.setAccessibilityLabel("Provider")
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        let index = selection.flatMap { providers.firstIndex(of: $0) } ?? providers.count
        if control.selectedSegment != index { control.selectedSegment = index }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator {
        let picker: ProviderPicker

        init(_ picker: ProviderPicker) { self.picker = picker }

        @objc func selectProvider(_ control: NSSegmentedControl) {
            let index = control.selectedSegment
            picker.selection = picker.providers.indices.contains(index) ? picker.providers[index] : nil
        }
    }
}

struct Panel: View {
    let model: Model
    let showsAll: Bool
    @State private var now = Date()
    @State private var refreshTurns = 0
    @State private var selected: Provider?
    @State private var expanded: Set<String> = []
    @State private var openAtLogin: Bool
    @State private var hidesEmails: Bool
    @State private var contentHeight: CGFloat = 420

    init(model: Model, showsAll: Bool = false) {
        self.model = model
        self.showsAll = showsAll
        _selected = State(initialValue: showsAll ? nil : Self.providers(of: model).first)
        // The demo neither reads nor changes the real settings.
        _openAtLogin = State(initialValue: !model.demo && SMAppService.mainApp.status == .enabled)
        _hidesEmails = State(initialValue: !model.demo && UserDefaults.standard.bool(forKey: "hideEmails"))
    }

    private static func providers(of model: Model) -> [Provider] {
        Provider.allCases.filter { provider in model.meters.contains { $0.provider == provider } }
    }

    private var providers: [Provider] { Self.providers(of: model) }

    var body: some View {
        VStack(spacing: 12) {
            header(now)
            if let problem = model.problem {
                Label(shown(problem), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
            if providers.count > 1 {
                ProviderPicker(providers: providers, selection: $selected)
            }
            if model.meters.isEmpty {
                Text(shown(noAccounts))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            } else {
                accounts(now)
            }
            footer
        }
        .padding(14)
        .frame(width: 426)
        .onAppear {
            selected = showsAll ? nil : providers.first
            model.tick()
        }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func shown(_ text: String) -> String { hidesEmails ? hideEmails(in: text) : text }

    private func accounts(_ now: Date) -> some View {
        let visible = selected.map { [$0] } ?? providers
        let available = (NSScreen.main?.visibleFrame.height ?? 800) - 175
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(visible, id: \.self) { provider in
                    let group = model.meters.filter { $0.provider == provider }
                    if selected == nil {
                        HStack(spacing: 8) {
                            Text(provider.name)
                                .font(.callout.weight(.semibold))
                            Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                    }
                    ForEach(group) { meter in
                        if meter.id != group.first?.id { Divider().padding(.horizontal, 14) }
                        AccountRow(
                            meter: hidesEmails ? meter.hidingEmails() : meter, launch: meter.launch, now: now,
                            compact: selected == nil, expanded: expanded.contains(meter.id)
                        ) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if expanded.remove(meter.id) == nil { expanded.insert(meter.id) }
                            }
                        }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                contentHeight = $0
            }
        }
        .id(selected)
        .frame(height: min(contentHeight, available))
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.08)))
    }

    private func header(_ now: Date) -> some View {
        let oldest = model.meters.filter { $0.error == nil }.compactMap(\.reading?.fetchedAt).min()
        let live = oldest.map { now.timeIntervalSince($0) < pollInterval + 30 } ?? false
        let busy = model.meters.contains(where: \.refreshing)
        return HStack(spacing: 8) {
            Image(systemName: "chart.bar.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected?.color ?? .secondary)
                .frame(width: 26, height: 26)
                .background((selected?.color ?? .secondary).opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
            Text("Usage Meter").font(.system(size: 15, weight: .semibold))
            Spacer()
            if !model.meters.isEmpty {
                Circle().fill(live ? Color.green : Color.orange).frame(width: 5, height: 5)
                    .accessibilityLabel(live ? "Up to date" : "Waiting for updates")
                Text("\(model.meters.count) account\(model.meters.count == 1 ? "" : "s") · updated \(ago(oldest, from: now))")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Button {
                refreshTurns += 1
                model.tick(force: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .rotationEffect(.degrees(360 * Double(refreshTurns)))
                    .animation(.easeInOut(duration: 0.45), value: refreshTurns)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(busy || model.meters.isEmpty)
            .help(busy ? "Updating accounts" : "Refresh all accounts")
            .accessibilityLabel("Refresh all accounts")
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Toggle("Open at login", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    if model.demo { return }
                    try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    openAtLogin = SMAppService.mainApp.status == .enabled
                }
            Toggle("Hide emails", isOn: $hidesEmails)
                .onChange(of: hidesEmails) { _, on in
                    if !model.demo { UserDefaults.standard.set(on, forKey: "hideEmails") }
                }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
        }
        .toggleStyle(.switch).controlSize(.mini).font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }
}

struct AccountRow: View {
    let meter: Meter
    let launch: String
    let now: Date
    let compact: Bool
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        let limits = meter.visibleLimits(at: now, expanded: expanded)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: compact ? 5 : 8) {
                    identity
                    if meter.reading == nil && meter.error == nil {
                        ForEach(0..<2, id: \.self) { _ in
                            Capsule().fill(.primary.opacity(0.07)).frame(height: 5).frame(height: 14)
                        }
                    }
                    ForEach(limits) { limit in
                        LimitBar(limit: limit, now: now, accent: meter.provider.color)
                    }
                    if let error = meter.error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange).lineLimit(expanded ? nil : 2)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, compact ? 9 : 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Hide account details" : "Show account details")
            .onHover { hovering = $0 }

            if expanded {
                details(limits)
                    .padding(.horizontal, 14).padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .background(.primary.opacity(hovering ? 0.035 : 0))
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var identity: some View {
        HStack(spacing: 7) {
            Text(meter.id).font(.system(size: 14, weight: .semibold))
                .lineLimit(1).truncationMode(.middle).layoutPriority(1)
            if let subtitle = meter.reading?.subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(subtitle)
            }
            Spacer(minLength: 0)
            if let headline = meter.headline(at: now) {
                let used = headline.used(at: now)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(used.rounded()))%")
                        .font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(usageColor(used.rounded(), scheme: scheme))
                        .contentTransition(.numericText())
                    Text(headline.label.lowercased()).font(.caption).foregroundStyle(.secondary)
                        .frame(minWidth: meter.provider == .codex ? 51 : 34, alignment: .leading)
                }
                .fixedSize()
            } else if meter.refreshing {
                ProgressView().controlSize(.small)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
        }
        .frame(minHeight: 21)
    }

    private func details(_ limits: [Limit]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider().padding(.bottom, 2)
            ForEach(limits.filter { $0.resetsAt != nil }) { limit in
                row("\(limit.label) resets", limit.resetsAt?.formatted(.dateTime.weekday().month().day().hour().minute()) ?? "")
            }
            ForEach(Array((meter.reading?.details ?? []).enumerated()), id: \.offset) { _, detail in
                row(detail.0, detail.1)
            }
            row("Checked", ago(meter.reading?.fetchedAt, from: now))
            HStack(spacing: 6) {
                Text(meter.launch)
                    .font(.system(size: 11, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(launch, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("Copy launch command")
                .accessibilityLabel(copied ? "Copied" : "Copy launch command")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.06)))
            .padding(.top, 3)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

func usageColor(_ percent: Double, scheme: ColorScheme, bar: Color? = nil) -> Color {
    if percent >= 90 { return scheme == .dark ? .red : Color(red: 0.78, green: 0.16, blue: 0.18) }
    if percent >= 70 {
        if bar != nil { return scheme == .dark ? .orange : Color(red: 0.72, green: 0.39, blue: 0.02) }
        return scheme == .dark ? .yellow : Color(red: 0.60, green: 0.45, blue: 0)
    }
    return bar ?? (scheme == .dark ? .green : Color(red: 0.04, green: 0.49, blue: 0.23))
}

struct LimitBar: View {
    let limit: Limit
    let now: Date
    let accent: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let used = limit.used(at: now)
        HStack(spacing: 10) {
            Text(limit.label)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            GeometryReader { geo in
                Capsule().fill(.primary.opacity(0.085))
                    .overlay(alignment: .leading) {
                        Capsule().fill(usageColor(used, scheme: scheme, bar: accent))
                            .frame(width: geo.size.width * min(max(used, 0), 100) / 100)
                    }
            }
            .frame(height: 5)
            .animation(.easeOut(duration: 0.35), value: used)
            Text("\(Int(used.rounded()))%")
                .fontWeight(.medium)
                .frame(width: 36, alignment: .trailing)
            Text(countdown(to: limit.resetsAt, from: now))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
                .help(limit.resetsAt.map { "Resets " + $0.formatted(.dateTime.weekday().month().day().hour().minute()) } ?? "")
        }
        .font(.callout).monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}
