import SwiftUI
import AppKit

/// Listedeki tek indirme: solda kategori ikonu, ortada ad / yüzde / çubuk / durum, sağda cam butonlar.
/// Her zaman görünen tek buton duraklat / devam ettir (hatada tekrar dene); hız sınırı ve sil, fare
/// satırın üstüne gelince görünür. Özel hız sınırı varsa ibre turuncu olarak hep görünür.
struct DownloadRow: View {
    @Environment(DownloadStore.self) private var store
    let item: DownloadItem
    @State private var hovering = false
    @State private var showingLimit = false

    private var isCompleted: Bool { item.status == .completed }
    private var isSelected: Bool { store.selection == item.id }

    var body: some View {
        HStack(spacing: 14) {
            CategoryIcon(category: item.category)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.fileName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(item.fileName)
                    Spacer(minLength: 0)
                    if !isCompleted {
                        Text(AppLanguage.percent(item.progress))
                            .accessibilityIdentifier("RowPercent")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
                // İlerleme çubuğu yalnızca devam eden indirmelerde; tamamlananda boş yer kaplamasın.
                if !isCompleted {
                    ProgressBar(value: item.progress, tint: barTint, glows: item.status == .downloading)
                }
                statusLine
            }

            actions
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 12)
        .background {
            if item.isFailed {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.error.opacity(0.08))
            }
        }
        .glassCard()
        .overlay {
            if item.isFailed {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.error.opacity(0.55), lineWidth: 1)
            } else if isSelected {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.75), lineWidth: 1.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { store.selection = item.id }
        // Çift tık: tamamlanan dosyayı aç (butonların tek tıklamasını geciktirmesin diye eşzamanlı).
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard isCompleted, let destination = item.destination else { return }
            if FileManager.default.fileExists(atPath: destination.path) {
                NSWorkspace.shared.open(destination)
            } else {
                NSSound.beep()
            }
        })
        // Tamamlanan dosya Finder'a ya da başka bir uygulamaya sürüklenebilir; diğer satırlar sürüklenmez.
        .modifier(FileDrag(file: isCompleted ? item.destination : nil))
        .contextMenu { contextMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.fileName), \(accessibilityStatus)")
    }

    // MARK: - Durum satırı

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: 8) {
            switch item.status {
            case .downloading:
                if item.speed > 0 {
                    Text([ByteFormat.speed(item.speed), item.remainingSeconds.map(ByteFormat.remaining)]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .fontWeight(.semibold)
                } else {
                    Text("Bağlanıyor…").foregroundStyle(Theme.secondaryText)
                }
                totalSize
            case .queued:
                Text("Sırada").foregroundStyle(Theme.secondaryText)
                totalSize
            case .processing:
                Text("Birleştiriliyor…").foregroundStyle(Theme.secondaryText)
                totalSize
            case .paused:
                Text("Duraklatıldı").foregroundStyle(Theme.secondaryText)
                Text(item.totalBytes > 0
                     ? "\(ByteFormat.size(item.downloadedBytes)) / \(ByteFormat.size(item.totalBytes))"
                     : ByteFormat.size(item.downloadedBytes))
                    .fontWeight(.semibold)
            case .completed:
                // Boyutu bilinmeyen (eski kayıt, akış) dosyada "0 B" yazmasın.
                if item.totalBytes > 0 {
                    Text(ByteFormat.size(item.totalBytes)).fontWeight(.semibold)
                }
                if let date = item.completedAt {
                    Text(Self.finished(date)).foregroundStyle(Theme.secondaryText)
                } else if let site = URL(string: item.url)?.host() {
                    Text(site.replacingOccurrences(of: "www.", with: "")).foregroundStyle(Theme.secondaryText)
                }
            case .failed(let message):
                Text(message)
                    .foregroundStyle(Theme.errorText)
                    .help(message)
            }
            if let limit = item.speedLimit, !isCompleted {
                Label(ByteFormat.speed(limit), systemImage: "gauge.with.dots.needle.33percent")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                    .help("Bu indirmeye özel hız sınırı")
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
    }

    @ViewBuilder
    private var totalSize: some View {
        if item.totalBytes > 0 {
            Text(ByteFormat.size(item.totalBytes)).foregroundStyle(Theme.secondaryText)
        }
    }

    /// "Bugün 14:32", "Dün 09:10", "28 Eki".
    static func finished(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute().locale(AppLanguage.locale))
        if calendar.isDateInToday(date) { return String(localized: "Bugün \(time)") }
        if calendar.isDateInYesterday(date) { return String(localized: "Dün \(time)") }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.locale))
    }

    private var barTint: Color {
        switch item.status {
        case .paused, .queued: Theme.doneBar.opacity(0.8)
        case .failed: Theme.error
        default: Theme.accent
        }
    }

    private var accessibilityStatus: String {
        switch item.status {
        case .downloading: String(localized: "indiriliyor, yüzde \(Int(item.progress * 100))")
        case .queued: String(localized: "sırada")
        case .processing: String(localized: "birleştiriliyor")
        case .paused: String(localized: "duraklatıldı, yüzde \(Int(item.progress * 100))")
        case .completed: String(localized: "tamamlandı")
        case .failed(let message): String(localized: "başarısız: \(message)")
        }
    }

    // MARK: - Butonlar

    @ViewBuilder
    private var actions: some View {
        let showSecondary = (hovering && !store.isScrolling) || showingLimit || isSelected
        HStack(spacing: 6) {
            if isCompleted {
                if showSecondary {
                    iconButton("folder", help: String(localized: "Klasörde göster")) { store.revealInFinder(item) }
                    iconButton("xmark", help: String(localized: "Listeden kaldır (dosya diskte kalır)")) { store.removeFromList(item) }
                }
            } else {
                if showSecondary || item.speedLimit != nil, !item.isFailed {
                    Button { showingLimit.toggle() } label: {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                    }
                    .buttonStyle(GlassIconButtonStyle(size: 36, tint: item.speedLimit == nil ? nil : Theme.accentText))
                    .help(item.speedLimit.map { "Hız sınırı: \(ByteFormat.speed($0))" } ?? "Hız sınırı")
                    .accessibilityLabel("Hız sınırı")
                    .popover(isPresented: $showingLimit, arrowEdge: .bottom) {
                        SpeedLimitMenu(current: item.speedLimit) { limit in
                            store.setSpeedLimit(limit, for: item)
                            showingLimit = false
                        }
                    }
                }
                if showSecondary {
                    iconButton("trash", help: String(localized: "İndirmeyi sil"), id: "RowDelete") { store.delete(item) }
                }
                iconButton(pauseSymbol, help: pauseHelp, id: "RowToggle") { store.togglePause(item) }
            }
        }
        .animation(.easeOut(duration: 0.15), value: showSecondary)
    }

    /// `id`: dile bağlı olmayan erişilebilirlik kimliği (arayüz testleri bununla bulur, Tests/MacUI).
    private func iconButton(_ symbol: String, help: String, id: String = "", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(GlassIconButtonStyle(size: 36))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityIdentifier(id)
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    private var pauseSymbol: String {
        switch item.status {
        case .paused: "play.fill"
        case .failed: "arrow.clockwise"
        default: "pause.fill"
        }
    }

    private var pauseHelp: String {
        switch item.status {
        case .paused: String(localized: "Devam et")
        case .failed: String(localized: "Tekrar dene")
        default: String(localized: "Duraklat")
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        if isCompleted {
            if let file = item.destination {
                Button("Aç") { NSWorkspace.shared.open(file) }
                    .keyboardShortcut(.return, modifiers: [])
                Button("Önizle") { QuickLook.shared.toggle(file) }
                    .keyboardShortcut(.space, modifiers: [])
            }
        } else {
            Button(pauseHelp) { store.togglePause(item) }
                .keyboardShortcut(.space, modifiers: [])
            Menu("Hız sınırı") {
                ForEach(SpeedLimitMenu.options, id: \.title) { option in
                    Toggle(option.title, isOn: Binding(
                        get: { item.speedLimit == option.limit },
                        set: { _ in store.setSpeedLimit(option.limit, for: item) }
                    ))
                }
            }
        }
        Button("Klasörde göster") { store.revealInFinder(item) }
            .keyboardShortcut("r")
        Button("Linki kopyala") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url, forType: .string)
        }
        .keyboardShortcut("c")
        Divider()
        if isCompleted {
            Button("Listeden kaldır") { store.removeFromList(item) }
                .keyboardShortcut(.delete, modifiers: [])
            Button("Çöpe taşı", role: .destructive) { store.delete(item) }
                .keyboardShortcut(.delete, modifiers: .command)
        } else {
            Button("İndirmeyi sil", role: .destructive) { store.delete(item) }
                .keyboardShortcut(.delete, modifiers: .command)
        }
    }
}

/// Satırı dosya olarak sürüklenebilir yapar; dosya yoksa hiçbir şey eklemez (boş sürükleme başlamasın).
private struct FileDrag: ViewModifier {
    let file: URL?

    func body(content: Content) -> some View {
        if let file, FileManager.default.fileExists(atPath: file.path) {
            content.onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }
        } else {
            content
        }
    }
}

/// Hız sınırı butonunun açtığı cam menü: bir indirmenin sınırı ya da (alt bardaki hız göstergesinden) genel sınır.
struct SpeedLimitMenu: View {
    let current: Int64?
    var title = String(localized: "Bu indirme için hız sınırı")
    /// İndirmeye özel sınırda, genel sınırın bunu kısıtladığı hatırlatılır.
    var showsGlobalNote = true
    let onSelect: (Int64?) -> Void
    @AppStorage(SettingsKey.globalLimitEnabled) private var limitEnabled = false
    @AppStorage(SettingsKey.globalLimitMB) private var limitMB = SettingsKey.defaultGlobalLimitMB

    static let options: [(title: String, limit: Int64?)] =
        [(String(localized: "Sınırsız"), nil)] + [1, 2, 5, 10, 25, 50].map { (String(localized: "\($0) MB/sn"), Int64($0) * 1_048_576) }

    /// Ayarlar'da listede olmayan bir değer (örn. 7 MB/sn) seçildiyse o da seçili olarak görünür.
    private var rows: [(title: String, limit: Int64?)] {
        guard let current, !Self.options.contains(where: { $0.limit == current }) else { return Self.options }
        return (Self.options + [(String(localized: "\(current / 1_048_576) MB/sn"), current)])
            .sorted { ($0.limit ?? 0) < ($1.limit ?? 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionLabel(title: title)
                .padding(.horizontal, 6)
                .padding(.bottom, 4)
            ForEach(rows, id: \.title) { option in
                let selected = current == option.limit
                Button { onSelect(option.limit) } label: {
                    HStack {
                        Text(option.title)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.accentText)
                        }
                    }
                }
                .buttonStyle(MenuRowButtonStyle(selected: selected))
            }
            if limitEnabled && showsGlobalNote {
                Text("Genel sınır \(Int(limitMB)) MB/sn; daha yüksek değerler bununla kısıtlanır.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
            }
        }
        .padding(10)
        .frame(width: 230)
    }
}
