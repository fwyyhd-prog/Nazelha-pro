import SwiftUI

// MARK: - السجل

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                if store.history.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 52))
                            .foregroundStyle(.white.opacity(0.35))
                        Text(store.tr("لا يوجد سجل بعد", "No history yet"))
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(store.tr("روابطك السابقة ستظهر هنا لإعادة تنزيلها بضغطة.",
                                      "Your previous links will appear here for one-tap re-download."))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(store.history) { entry in
                                historyRow(entry)
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .navigationTitle(store.tr("السجل", "History"))
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackToHomeButton() }
                if !store.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Text(store.tr("مسح", "Clear"))
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .confirmationDialog(store.tr("مسح السجل بالكامل؟", "Clear all history?"),
                                isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button(store.tr("مسح السجل", "Clear history"), role: .destructive) {
                    store.clearHistory()
                }
                Button(store.tr("إلغاء", "Cancel"), role: .cancel) { }
            }
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            Button {
                store.pendingURL = entry.url
                store.selectedTab = 0
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.accentEnd.opacity(0.18))
                            .frame(width: 44, height: 44)
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(Theme.accentEnd)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text("\(entry.platform) • \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                        Text(entry.url)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.4))
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                store.removeHistory(entry)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red.opacity(0.85))
            }
        }
        .padding(14)
        .cardStyle()
    }
}

// MARK: - الإعدادات

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var healthResult: String?
    @State private var isTestingHealth = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(store.tr("عنوان الخادم (مثال: https://example.com)",
                                       "Server URL (e.g. https://example.com)"),
                              text: $store.settings.serverURL)
                        .focused($fieldFocused)
                        .submitLabel(.done)
                        .onSubmit { fieldFocused = false }
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(store.tr("مفتاح API", "API key"), text: $store.settings.apiKey)
                        .focused($fieldFocused)
                        .submitLabel(.done)
                        .onSubmit { fieldFocused = false }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await testHealth() }
                    } label: {
                        HStack {
                            Label(store.tr("اختبار الاتصال بالخادم", "Test server connection"),
                                  systemImage: "antenna.radiowaves.left.and.right")
                            if isTestingHealth {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isTestingHealth)
                    if let healthResult {
                        Text(healthResult)
                            .font(.footnote)
                            .foregroundStyle(healthResult.contains("✓") ? .green : .orange)
                    }
                } header: {
                    Text(store.tr("خادم الاستخراج الخاص بك", "Your extraction server"))
                } footer: {
                    Text(store.tr("الروابط المباشرة للملفات تعمل بدون خادم. روابط المنصات وصفحات الويب والبث (HLS/DASH) تحتاج خادمك الخاص — طريقة نشره في ملف README داخل المشروع. يُحفظ العنوان والمفتاح محليًا على جهازك فقط.",
                                  "Direct file links work without a server. Platform links, web pages and streams (HLS/DASH) need your own server — see the project README. URL and key are stored only on your device."))
                }

                Section(store.tr("التنزيل", "Downloads")) {
                    Picker(store.tr("الجودة الافتراضية", "Default quality"),
                           selection: $store.settings.defaultQuality) {
                        Text(store.tr("الأعلى النظيفة بدون علامة مائية", "Best clean, no watermark")).tag("highest")
                        Text(store.tr("متوازنة (حتى 720p)", "Balanced (up to 720p)")).tag("balanced")
                        Text(store.tr("صوت فقط", "Audio only")).tag("audio")
                    }
                    Picker(store.tr("تنزيلات متزامنة", "Simultaneous downloads"),
                           selection: $store.settings.maxConcurrent) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    Toggle(store.tr("التحميل عبر Wi-Fi فقط (تحذير عند بيانات الجوال)",
                                    "Wi-Fi only (warn on cellular)"),
                           isOn: $store.settings.wifiOnly)
                    HStack {
                        Text(store.tr("الشبكة الحالية", "Current network"))
                        Spacer()
                        Text(networkStatusText)
                            .foregroundStyle(.secondary)
                    }
                }

                Section(store.tr("المظهر واللغة", "Appearance & language")) {
                    Picker(store.tr("اللغة", "Language"), selection: $store.settings.language) {
                        Text("العربية").tag("ar")
                        Text("English").tag("en")
                    }
                    Picker(store.tr("الثيم", "Theme"), selection: $store.settings.theme) {
                        Text(store.tr("داكن", "Dark")).tag("dark")
                        Text(store.tr("فاتح", "Light")).tag("light")
                        Text(store.tr("حسب النظام", "System")).tag("system")
                    }
                }

                Section(store.tr("التخزين", "Storage")) {
                    HStack {
                        Text(store.tr("حجم المكتبة", "Library size"))
                        Spacer()
                        Text(FormatHelper.bytes(store.totalStorageBytes))
                            .foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) {
                        store.deleteAllCompleted()
                    } label: {
                        Text(store.tr("حذف كل ملفات المكتبة", "Delete all library files"))
                    }
                    Button(role: .destructive) {
                        store.clearHistory()
                    } label: {
                        Text(store.tr("مسح السجل", "Clear history"))
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("نزّلها Pro — Nazzelha Pro")
                            .font(.headline)
                        Text(store.tr("يقبل أي رابط: ملفات مباشرة بأي نوع، منصات التواصل، أي صفحة ويب، وبث HLS/DASH عبر خادمك. يفضّل دائمًا المصدر الأصلي بدون علامة مائية متى توفر، ولا يقصّ أو يعالج الفيديو لإخفاء علامة مطبوعة. المحتوى المحمي بـ DRM أو خلف تسجيل دخول/دفع لا يمكن استخراجه. نزّل فقط المحتوى الذي تملك حق تنزيله.",
                                      "Accepts any link: direct files of any type, social platforms, any web page, and HLS/DASH streams via your server. Always prefers the original source without a watermark when available, and never crops or processes video to hide a printed watermark. DRM-protected or login/paywalled content cannot be extracted. Only download content you have the right to download."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(store.tr("عن التطبيق", "About"))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(store.tr("الإعدادات", "Settings"))
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackToHomeButton() }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(store.tr("تم", "Done")) { fieldFocused = false }
                        .bold()
                }
            }
        }
    }

    private var networkStatusText: String {
        if !store.isConnected { return store.tr("غير متصل", "Offline") }
        return store.isOnWiFi ? "Wi-Fi" : store.tr("بيانات جوال", "Cellular")
    }

    private func testHealth() async {
        isTestingHealth = true
        defer { isTestingHealth = false }
        do {
            healthResult = try await store.apiClient.healthCheck()
        } catch {
            healthResult = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
