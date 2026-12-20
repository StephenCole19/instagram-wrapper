import SwiftUI

/// What native.js reads off Instagram's hidden page.
struct PageState: Decodable, Equatable {
    var path = ""
    var overlay = false
    var inbox: Inbox?
    var chat: Chat?

    struct Inbox: Decodable, Equatable {
        let account: String
        let rows: [Row]
    }
    struct Row: Decodable, Equatable {
        let title: String
        let subtitle: String
        let time: String
        let unread: Bool
        let avatars: [String]
    }
    struct Chat: Decodable, Equatable {
        let title: String
        let subtitle: String?
        let avatar: String?
        let items: [Item]
    }
    struct Item: Decodable, Equatable, Identifiable {
        let id: String
        let kind: String // "time" or "message"
        let text: String?
        let outgoing: Bool
        let sender: String?
        let image: String?
        let reel: Bool?
        let post: Bool?
        let caption: String?
    }

    var isNative: Bool { path.hasPrefix("/direct/inbox") || path.hasPrefix("/direct/t/") }
}

struct InboxView: View {
    @ObservedObject var browser: Browser
    let opened: (String) -> Void

    var body: some View {
        let inbox = browser.page.inbox
        List {
            ForEach(Array((inbox?.rows ?? []).enumerated()), id: \.offset) { index, row in
                Button { opened(row.title); browser.openThread(index: index, title: row.title) } label: { InboxRow(row: row) }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        }
        .listStyle(.plain)
        .overlay { if inbox == nil { ProgressView() } }
        .navigationTitle(inbox.map(\.account).flatMap { $0.isEmpty ? nil : $0 } ?? "Messages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Log out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        browser.askLogout = true
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

private struct InboxRow: View {
    let row: PageState.Row

    var body: some View {
        HStack(spacing: 12) {
            Avatar(urls: row.avatars, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.body.weight(row.unread ? .semibold : .regular)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(row.subtitle).lineLimit(1)
                    if !row.time.isEmpty { Text("· \(row.time)").layoutPriority(1) }
                }
                .font(.subheadline.weight(row.unread ? .semibold : .regular))
                .foregroundStyle(row.unread ? .primary : .secondary)
            }
            Spacer(minLength: 0)
            if row.unread { Circle().fill(.tint).frame(width: 9, height: 9) }
        }
        .contentShape(Rectangle())
    }
}

struct Avatar: View {
    let urls: [String]
    let size: CGFloat

    var body: some View {
        let first = urls.first.flatMap(URL.init(string:))
        if urls.count > 1, let second = URL(string: urls[1]) {
            // Group chats: two overlapping faces, like most messengers.
            ZStack(alignment: .bottomTrailing) {
                circle(first, size * 0.7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                circle(second, size * 0.7).overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
            }
            .frame(width: size, height: size)
        } else {
            circle(first, size)
        }
    }

    private func circle(_ url: URL?, _ side: CGFloat) -> some View {
        RemoteImage(url: url, fill: true)
            .frame(width: side, height: side)
            .clipShape(Circle())
    }
}

struct ChatView: View {
    @ObservedObject var browser: Browser
    let fallbackTitle: String
    @State private var draft = ""

    var body: some View {
        let chat = browser.page.chat
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(chat?.items ?? []) { item in
                        if item.kind == "time" {
                            Text(item.text ?? "").font(.caption).foregroundStyle(.secondary).padding(.vertical, 10)
                        } else {
                            MessageRow(item: item) { browser.tap(item) }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat?.items.last?.id) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } }
            }
            .overlay { if chat == nil { ProgressView() } }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    Avatar(urls: chat?.avatar.map { [$0] } ?? [], size: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(chat?.title ?? fallbackTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let sub = chat?.subtitle { Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    browser.send(draft)
                    draft = ""
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
                }
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct MessageRow: View {
    let item: PageState.Item
    let tap: () -> Void

    var body: some View {
        VStack(alignment: item.outgoing ? .trailing : .leading, spacing: 2) {
            if let sender = item.sender, !item.outgoing {
                Text(sender).font(.caption2).foregroundStyle(.secondary).padding(.leading, 12)
            }
            if let image = item.image.flatMap(URL.init(string:)) {
                Button(action: tap) {
                    RemoteImage(url: image, fill: false)
                    .frame(maxWidth: 220, maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(alignment: .bottomLeading) {
                        if item.reel == true {
                            Image(systemName: "play.fill").font(.title3).foregroundStyle(.white)
                                .shadow(radius: 3).padding(10)
                        }
                    }
                }
                .buttonStyle(.plain)
                if let caption = item.caption, !caption.isEmpty {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: 220, alignment: .leading)
                }
            }
            if let text = item.text, !text.isEmpty {
                Text(text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(item.outgoing ? .white : .primary)
                    .background(item.outgoing ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemBackground)),
                                in: RoundedRectangle(cornerRadius: 18))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: item.outgoing ? .trailing : .leading)
        .padding(item.outgoing ? .leading : .trailing, 48)
        .id(item.id)
    }
}

/// AsyncImage cancels its download whenever the chat redraws and never retries,
/// so media stayed grey. This finishes each download once and caches it.
struct RemoteImage: View {
    let url: URL?
    let fill: Bool
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Color(.secondarySystemFill).frame(minWidth: fill ? nil : 200, minHeight: fill ? nil : 260)
            }
        }
        .task(id: url) { image = await ImageLoader.load(url) }
    }
}

@MainActor
enum ImageLoader {
    private static let cache = NSCache<NSURL, UIImage>()
    private static var inFlight: [URL: Task<UIImage?, Never>] = [:]

    static func load(_ url: URL?) async -> UIImage? {
        guard let url else { return nil }
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let task = inFlight[url] ?? Task {
            // Unstructured, so a view that redraws mid-download doesn't cancel it.
            let data = try? await URLSession.shared.data(from: url).0
            return data.flatMap(UIImage.init(data:))
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}
