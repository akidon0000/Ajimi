import SwiftUI

/// アプリの設定（⌘,）。Ajimi について、開発者、ロードマップ、支援、ライセンス。
struct AppSettingsView: View {
    let pullRequests: PullRequestModel

    var body: some View {
        TabView {
            SettingsView(model: pullRequests)
                .tabItem { Label("PR", systemImage: "arrow.triangle.pull") }
            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
            DeveloperTab()
                .tabItem { Label("Developer", systemImage: "person.crop.circle") }
            RoadmapTab()
                .tabItem { Label("Roadmap", systemImage: "map") }
            SupportTab()
                .tabItem { Label("Support", systemImage: "heart") }
            LicensesTab()
                .tabItem { Label("Licenses", systemImage: "doc.text") }
        }
        .frame(width: 560, height: 420)
    }
}

/// 設定の中の links。
enum AppLinks {
    static let repository = URL(string: "https://github.com/akidon0000/Ajimi")!
    static let issues = URL(string: "https://github.com/akidon0000/Ajimi/issues")!
    static let license = URL(string: "https://github.com/akidon0000/Ajimi/blob/main/LICENSE")!
    static let developer = URL(string: "https://github.com/akidon0000")!
    static let sponsors = URL(string: "https://github.com/sponsors/akidon0000")!
}

private struct TabPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }
}

private struct AboutTab: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(short) (\(build))"
    }

    var body: some View {
        TabPage {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ajimi")
                        .font(.title2.bold())
                    Text("Version \(version)")
                        .foregroundStyle(.secondary)
                }
            }
            Text("Ajimi checks the accessibility of iOS apps on the simulator. It shows the VoiceOver reading order and what is read, audits the screen, and lets you operate and set up the simulator.")
            Text("Copyright 2026 akidon0000. Apache License 2.0.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Link("Source code on GitHub", destination: AppLinks.repository)
            Link("Report a problem or ask for a feature", destination: AppLinks.issues)
        }
    }
}

private struct DeveloperTab: View {
    var body: some View {
        TabPage {
            Text("akidon0000")
                .font(.title2.bold())
            Text("Ajimi is developed by akidon0000 as an open source project for people who build iOS apps and care about accessibility.")
            Divider()
            Link("akidon0000 on GitHub", destination: AppLinks.developer)
        }
    }
}

private struct RoadmapTab: View {
    private struct Item: Identifiable {
        let id = UUID()
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
        let state: LocalizedStringKey
    }

    private let items: [Item] = [
        Item(title: "Camera: taking photos and reading QR codes", detail: "Support the shutter (photo output) and return QR results from the simulated camera.", state: "Planned"),
        Item(title: "A separate window for VoiceOver controls", detail: "Move the VoiceOver buttons and the reading text out of the bottom bar into their own window.", state: "Considering"),
        Item(title: "Routes: choose a playback method", detail: "Keep the simctl speed playback or the per-point timing playback, after trying both.", state: "Considering"),
        Item(title: "More accessibility audits", detail: "Add checks for more kinds of problems and show how to fix them.", state: "Planned"),
        Item(title: "Signed and notarized releases", detail: "Distribute a signed build so it opens without extra steps.", state: "Planned")
    ]

    var body: some View {
        TabPage {
            Text("What we plan to work on. The order and the contents can change.")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(item.title)
                            .font(.headline)
                        Text(item.state)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    Text(item.detail)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Link("Ideas and requests are welcome on GitHub", destination: AppLinks.issues)
        }
    }
}

private struct SupportTab: View {
    var body: some View {
        TabPage {
            Text("Support Ajimi")
                .font(.title2.bold())
            Text("Ajimi is free. If it helps your work, you can support its development, or just star the project and tell others about it.")
            Divider()
            Link("Sponsor on GitHub", destination: AppLinks.sponsors)
            Link("Star the project on GitHub", destination: AppLinks.repository)
        }
    }
}

private struct LicensesTab: View {
    var body: some View {
        TabPage {
            Text("Ajimi")
                .font(.headline)
            Text("Apache License, Version 2.0. You may use, change and share it under the terms of the license.")
            Link("Read the license", destination: AppLinks.license)
            Divider()
            Text("Third-party software")
                .font(.headline)
            Text("Ajimi does not bundle libraries other than Apple’s system frameworks. The sample app (DemoApp) uses Realm Swift (Apache License 2.0), which is not part of Ajimi.")
        }
    }
}
