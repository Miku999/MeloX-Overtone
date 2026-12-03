import SwiftUI

private enum SettingsAccountSheet: String, Identifiable {
    case neteaseLogin
    case kugouLogin

    var id: String { rawValue }
}

struct SettingsAccountSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library

    @State private var presentedSheet: SettingsAccountSheet?
    @State private var showsLogoutConfirmation = false
    /// `KugouAuthStore` 是静态枚举，SwiftUI 观察不到它的变化，
    /// 用一个本地状态在登录页关闭 / 退出登录时手动同步。
    @State private var kugouLoggedIn = false

    var body: some View {
        VStack(spacing: 32) {
            VStack(alignment: .leading, spacing: 10) {
                accountOverview

                if !library.isLoggedIn {
                    Text("ui.settings.account.cookie.footer")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                }
            }

            accountActions

            kugouCard

            if library.isLoggedIn {
                logoutCard
            }
        }
        .onAppear { syncKugouState() }
        .task(id: settings.cookie) {
            await library.refresh()
        }
        .sheet(item: $presentedSheet, onDismiss: syncKugouState) { destination in
            switch destination {
            case .neteaseLogin:
                NavigationStack {
                    NeteaseLoginView()
                }
            case .kugouLogin:
                NavigationStack {
                    KugouLoginView()
                }
            }
        }
        .confirmationDialog(
            "ui.settings.account.logout.confirmation",
            isPresented: $showsLogoutConfirmation
        ) {
            Button("ui.settings.account.logout", role: .destructive) {
                logout()
            }
        } message: {
            Text(
                AppFeatureAvailability.downloads
                    ? L10n.string("ui.settings.account.logout.message.downloads")
                    : L10n.string("ui.settings.account.logout.message")
            )
        }
    }

    @ViewBuilder
    private var accountOverviewContent: some View {
        if library.isLoggedIn, let profile = library.profile {
            NavigationLink(value: SettingsRoute.accountHome) {
                HStack(spacing: 16) {
                    accountAvatar(profile)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(profile.nickname)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(accountSubtitle(profile))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("ui.settings.account.open.hint")
        } else if library.isLoggedIn {
            HStack(spacing: 16) {
                ProgressView()
                    .frame(width: 60, height: 60)

                VStack(alignment: .leading, spacing: 5) {
                    Text("ui.settings.account.netease_account")
                        .font(.title3.weight(.semibold))
                    Text("ui.settings.account.loading")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Button {
                presentedSheet = .neteaseLogin
            } label: {
                HStack(spacing: 16) {
                    Image(
                        systemName:
                            "person.crop.circle.badge.plus"
                    )
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
                    .frame(width: 60, height: 60)
                    .background(.quaternary, in: .circle)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("ui.settings.account.login")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)

                        Text("ui.settings.account.login.subtitle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private var accountOverview: some View {
        accountOverviewContent
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(
                maxWidth: .infinity,
                minHeight: 100,
                alignment: .leading
            )
            .background {
                RoundedRectangle(
                    cornerRadius: 28,
                    style: .continuous
                )
                .fill(
                    Color(
                        uiColor:
                            .secondarySystemGroupedBackground
                    )
                )
            }
    }

    private var accountActions: some View {
        Section {
            VStack(spacing: 0) {
                accountLink(.recognition, title: "ui.recognition.title", symbol: "waveform")
                Divider()
                accountLink(.privateMessages, title: "ui.messages.private.title", symbol: "bubble.left.and.bubble.right")
                    .disabled(!library.isLoggedIn)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
        }
    }

    private func accountLink(_ route: SettingsRoute, title: LocalizedStringKey, symbol: String) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: symbol).frame(width: 30)
                Text(title)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var logoutCard: some View {
        Button(role: .destructive) {
            showsLogoutConfirmation = true
        } label: {
            HStack(spacing: 14) {
                Image(
                    systemName:
                        "rectangle.portrait.and.arrow.right"
                )
                .font(.title3.weight(.medium))
                .frame(width: 30)

                Text("ui.settings.account.logout")
                    .font(.body.weight(.medium))

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(minHeight: 60)
            .contentShape(.rect)
            .foregroundStyle(.red)
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(
                cornerRadius: 26,
                style: .continuous
            )
            .fill(
                Color(
                    uiColor:
                        .secondarySystemGroupedBackground
                )
            )
        }
    }

    /// 酷狗音乐账号卡。
    ///
    /// 与网易云 / QQ 各自独立：这里只负责酷狗自己的登录态，
    /// 切不切音源都不影响，退出酷狗也不会动另外两边。
    private var kugouCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                presentedSheet = .kugouLogin
            } label: {
                HStack(spacing: 16) {
                    kugouAvatar

                    VStack(alignment: .leading, spacing: 5) {
                        Text("ui.kugou.title")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(kugouSubtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(
                    maxWidth: .infinity,
                    minHeight: 92,
                    alignment: .leading
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if kugouLoggedIn {
                Button(role: .destructive) {
                    logoutKugou()
                } label: {
                    Text("ui.kugou.logout")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                }
                .buttonStyle(.plain)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    Color(
                        uiColor: .secondarySystemGroupedBackground
                    )
                )
        }
    }

    private var kugouAvatar: some View {
        AsyncImage(
            url: KugouAuthStore.avatarURLString.isEmpty
                ? nil
                : URL(string: KugouAuthStore.avatarURLString)
        ) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                Image(systemName: "music.note.list")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 60, height: 60)
        .background(.quaternary, in: .circle)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private var kugouSubtitle: String {
        guard kugouLoggedIn else {
            return L10n.string("ui.kugou.login.subtitle")
        }
        let name = KugouAuthStore.nickname
        return name.isEmpty ? L10n.string("ui.kugou.title") : name
    }

    private func syncKugouState() {
        kugouLoggedIn = KugouAuthStore.isLoggedIn
    }

    private func logoutKugou() {
        KugouAuthStore.clear()
        syncKugouState()
        Task { await KugouWebCookieStore.clear() }
    }

    private func accountAvatar(_ profile: AccountProfile) -> some View {
        AsyncImage(url: profile.artworkURL) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                Image(systemName: "person.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 60, height: 60)
        .background(.quaternary, in: .circle)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private func accountSubtitle(_ profile: AccountProfile) -> String {
        if let detail = library.accountDetail, detail.level > 0 {
            return L10n.format(
                "ui.settings.account.subtitle.level",
                detail.level,
                profile.id
            )
        }
        return L10n.format("ui.settings.account.subtitle", profile.id)
    }

    private func logout() {
        settings.clearAccount()
        library.clearAccountData()
        Task {
            await NeteaseWebCookieStore.clear()
        }
    }
}
