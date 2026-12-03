import SwiftUI

struct KazumiTVRoot: View {
    @State private var rules = TVRulesStore()
    @State private var playerRouter = TVPlayerPresentationRouter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            TVHomeView(rules: rules, play: play)
        }
        .preferredColorScheme(.dark)
        .tint(TVStyle.accent)
        .fullScreenCover(item: Binding(get: { playerRouter.presented }, set: { value in
            if value == nil { playerRouter.dismiss() }
        }), onDismiss: { playerRouter.didDismiss() }) { item in
            TVPlayerPresentationView(item: item, router: playerRouter)
        }
        .alert("无法打开播放器", isPresented: Binding(get: { playerRouter.error != nil }, set: { if !$0 { playerRouter.error = nil } })) {
            Button("确定") { playerRouter.error = nil }
        } message: { Text(playerRouter.error ?? "") }
        .onChange(of: scenePhase) { _, phase in
            NSLog("B33 scenePhase=%@", String(describing: phase))
            if phase == .background { playerRouter.dismiss(discardPending: true) }
        }
    }
    private func play(_ request: TVPlaybackRequest) {
        // A resolver completing after backgrounding must not reopen playback.
        guard scenePhase == .active else { return }
        playerRouter.open(request)
    }
}

struct TVHomeView: View {
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    @State private var model = TVBrowseModel()
    @State private var featured: BangumiItem?
    @State private var calendar: [BangumiItem] = []
    @State private var loadedCalendar = false
    @State private var didAppear = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 36) {
                    Label("KAZUMI TV", systemImage: "sparkles.tv").font(.title2.bold()).foregroundStyle(TVStyle.accent)
                    Spacer()
                    NavigationLink { TVSearchView(rules: rules, play: play) } label: { Label("搜索", systemImage: "magnifyingglass") }.focused($searchFocused)
                    NavigationLink { TVSettingsView(rules: rules, play: play) } label: { Label("设置", systemImage: "gearshape") }
                }.focusSection()
                if let item = featured ?? model.items.first {
                    ZStack(alignment: .leading) {
                        TVBackdrop(item: item)
                        HStack(spacing: 80) {
                            VStack(alignment: .leading, spacing: 20) {
                                Text("BANGUMI · 正在热门").font(.callout.weight(.semibold)).tracking(3).foregroundStyle(TVStyle.accent)
                                Text(item.displayName).font(.system(size: 52, weight: .bold)).lineLimit(2)
                                Text([item.airDate.prefix(4).description, item.eps > 0 ? "\(item.eps) 话" : "", item.ratingScore > 0 ? "★ \(item.ratingScore)" : ""].filter { !$0.isEmpty }.joined(separator: "   ·   ")).foregroundStyle(.secondary)
                                Text(item.supportingText).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                NavigationLink { TVDetailView(initial: item, rules: rules, play: play) } label: { Label("查看番剧", systemImage: "play.fill") }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            TVPosterImage(item: item).frame(width: 235, height: 360).clipShape(RoundedRectangle(cornerRadius: 18)).shadow(color: .black.opacity(0.5), radius: 25, y: 15)
                        }.padding(.horizontal, 60).padding(.vertical, 36)
                    }.frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 28)).focusSection()
                }
                if model.loading { ProgressView("正在加载 Bangumi…") }
                if let error = model.error { TVRetryView(message: error) { Task { await model.home() } } }
                TVSectionHeading(title: "正在热门", subtitle: "Bangumi 趋势榜")
                TVPosterShelf(items: model.items, rules: rules, play: play, onFocus: { featured = $0 })
                TVSectionHeading(title: "今日放送", subtitle: "Bangumi 放送日历")
                if !loadedCalendar { ProgressView("正在加载放送日历…") }
                else if calendar.isEmpty { Text("今日暂无放送资料，或日历请求未能完成。").foregroundStyle(.secondary) }
                TVPosterShelf(items: calendar, rules: rules, play: play)
            }.padding(.horizontal, 64).padding(.vertical, 40)
        }
        .background(TVStyle.canvas.ignoresSafeArea())
        .task { await model.home() }
        .task {
            guard !loadedCalendar else { return }
            let days = await BangumiAPI.calendar()
            guard !Task.isCancelled else { return }
            let today = DateTimeHelper.isoWeekday(Date()) - 1
            calendar = days.indices.contains(today) ? days[today] : []
            loadedCalendar = true
        }
        .onAppear { if !didAppear { searchFocused = true; didAppear = true } }
    }
}

struct TVSettingsView: View {
    @AppStorage(TVPlayerPresentationStyle.preferenceKey) private var playerStyle = TVPlayerPresentationStyle.original.rawValue
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            Text("设置").font(.largeTitle.bold())
            NavigationLink { TVRulesView(store: rules) } label: { Label("播放来源 · 已安装 \(rules.plugins.count) 个", systemImage: "square.stack.3d.up") }
            NavigationLink("Developer Tools") {
                VStack(alignment: .leading, spacing: 36) {
                    Text("Developer Tools").font(.largeTitle.bold())
                    Picker("Player Presentation", selection: $playerStyle) {
                        ForEach(TVPlayerPresentationStyle.allCases) { style in
                            Text(style.title).tag(style.rawValue)
                        }
                    }
                    Text("默认 Original Player；选择仅影响下一次开片。Experimental 尚未完成操作验收。")
                        .font(.callout).foregroundStyle(.secondary)
                    if let url = Bundle.main.url(forResource: "phase1-test", withExtension: "mp4", subdirectory: "Media") {
                        Button("播放本地测试影片") { play(TVPlaybackRequest(url: url, title: "Kazumi TV", episodeName: "本地测试影片")) }
                    }
                    NavigationLink("播放器与 Core 工具") { PlaybackHome(presentRequest: play) }
                }.padding(80)
            }
            Text("Kazumi TV · MPVKit\n需要网页脚本、登录或验证码的来源有独立能力边界。").font(.callout).foregroundStyle(.secondary)
            Spacer()
        }.padding(80).frame(maxWidth: .infinity, alignment: .leading).background(TVStyle.canvas.ignoresSafeArea())
    }
}

struct TVSearchView: View {
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    @State private var query = ""
    @State private var submitted = ""
    @State private var model = TVBrowseModel()
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text("搜索番剧").font(.largeTitle.bold())
                HStack(spacing: 32) {
                    TextField("番剧名称或 id:12345", text: $query)
                        .submitLabel(.search).focused($fieldFocused)
                        .onSubmit { submit() }
                    Button("搜索") { submit() }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.focusSection()
                if !model.searched {
                    Text("试试这些名字").foregroundStyle(.secondary)
                    HStack(spacing: 36) {
                        ForEach(["学生会也有洞", "葬送的芙莉莲", "孤独摇滚"], id: \.self) { title in
                            Button(title) { query = title; submit() }
                        }
                    }.focusSection()
                }
                if model.loading { ProgressView("正在搜索…") }
                if let error = model.error {
                    TVRetryView(message: error) { submit() }
                } else if model.searched && !model.loading && model.items.isEmpty {
                    Text("没有找到匹配的番剧。试试其他名称。").font(.title3)
                }
                if !submitted.isEmpty { Text("“\(submitted)” · \(model.items.count) 个结果").foregroundStyle(.secondary) }
                TVPosterGrid(items: model.items, rules: rules, play: play)
                if model.canLoadMore {
                    Button("加载更多") { Task { await model.search(submitted, more: true) } }.disabled(model.loading)
                }
            }.padding(64)
        }
        .task { fieldFocused = true }
    }
    private func submit() {
        guard !model.loading else { return }
        submitted = query
        fieldFocused = false
        Task { await model.search(submitted) }
    }
}

struct TVDetailView: View {
    let initial: BangumiItem
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    @State private var loaded: BangumiItem?
    @State private var loading = true
    @State private var error: String?
    @State private var expanded = false
    private var item: BangumiItem { loaded ?? initial }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    ZStack(alignment: .leading) {
                        TVBackdrop(item: item)
                        HStack(alignment: .center, spacing: 65) {
                            TVPosterImage(item: item).frame(width: 260, height: 400).clipShape(RoundedRectangle(cornerRadius: 18)).shadow(color: .black.opacity(0.5), radius: 25, y: 15)
                            VStack(alignment: .leading, spacing: 24) {
                                Text(item.displayName).font(.system(size: 52, weight: .bold)).lineLimit(3)
                                if item.name != item.displayName { Text(item.name).font(.title3).foregroundStyle(.secondary) }
                                HStack(spacing: 22) {
                                    if item.ratingScore > 0 { Label(item.ratingScore.formatted(), systemImage: "star.fill").foregroundStyle(TVStyle.accent) }
                                    Text(String(item.airDate.prefix(4)))
                                    Text(item.eps > 0 ? "\(item.eps) 话" : "话数待定")
                                    Text(item.type == 2 ? "动画" : "Bangumi")
                                }.font(.headline)
                                Text(item.supportingText).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                if loading { ProgressView("正在更新详情…") }
                                NavigationLink { TVSourcesView(subject: item, rules: rules, play: play) } label: { Label("选择来源与集数", systemImage: "play.fill") }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(48)
                    }.clipShape(RoundedRectangle(cornerRadius: 28)).focusSection()
                    VStack(alignment: .leading, spacing: 20) {
                        TVSectionHeading(title: "故事简介", subtitle: item.airDateText)
                        if expanded {
                            ForEach(Array(item.summary.split(separator: "\n", omittingEmptySubsequences: true).enumerated()), id: \.offset) { _, paragraph in
                                Text(String(paragraph)).font(.title3).lineSpacing(8).focusable().focusEffectDisabled()
                            }
                        } else { Text(item.summary.isEmpty ? "暂无简介" : item.summary).font(.title3).lineSpacing(8).lineLimit(3) }
                        if !item.summary.isEmpty { Button(expanded ? "收起简介" : "展开简介") { expanded.toggle() }.id("summary-toggle") }
                        if let error { TVRetryView(message: error) { Task { await load() } } }
                    }.padding(36).background(TVStyle.panel, in: RoundedRectangle(cornerRadius: 24)).focusSection()
                }.padding(64)
            }.background(TVStyle.canvas.ignoresSafeArea()).task { if loaded == nil { await load() } }
            .onChange(of: expanded) { _, _ in
                withAnimation { scroll.scrollTo("summary-toggle", anchor: .bottom) }
            }
        }
    }
    private func load() async {
        loading = true; error = nil
        let result = await BangumiAPI.info(id: initial.id)
        guard !Task.isCancelled else { loading = false; return }
        if let result { loaded = result } else { error = "详情加载失败，当前显示已有资料。" }
        loading = false
    }
}

struct TVPosterImage: View {
    let item: BangumiItem
    var body: some View {
        AsyncImage(url: URL(string: item.largeImage)) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack { Color(white: 0.15); Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.secondary) }
        }.clipped()
    }
}

struct TVPosterCard: View {
    let item: BangumiItem
    var onFocus: ((BangumiItem) -> Void)? = nil
    @Environment(\.isFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TVPosterImage(item: item).frame(width: 215, height: 330).clipShape(RoundedRectangle(cornerRadius: 12))
            Text(item.displayName).font(.system(size: 24, weight: .semibold)).lineLimit(2)
                .multilineTextAlignment(.leading).frame(width: 215, height: 72, alignment: .topLeading)
        }.padding(10).shadow(color: .black.opacity(focused ? 0.6 : 0.15), radius: focused ? 24 : 5, y: 12)
            .animation(.easeOut(duration: 0.18), value: focused)
            .onChange(of: focused) { _, value in if value { onFocus?(item) } }
    }
}

struct TVPosterShelf: View {
    let items: [BangumiItem]
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    var onFocus: ((BangumiItem) -> Void)? = nil
    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 30) {
                ForEach(items) { item in
                    NavigationLink { TVDetailView(initial: item, rules: rules, play: play) } label: { TVPosterCard(item: item, onFocus: onFocus) }
                        .buttonStyle(.card)
                }
            }.padding(.vertical, 26).padding(.horizontal, 16)
        }.focusSection()
    }
}

struct TVPosterGrid: View {
    let items: [BangumiItem]
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 235), spacing: 35)], alignment: .leading, spacing: 38) {
            ForEach(items) { item in
                NavigationLink { TVDetailView(initial: item, rules: rules, play: play) } label: { TVPosterCard(item: item) }
                    .buttonStyle(.card)
            }
        }.padding(.vertical, 24).focusSection()
    }
}

struct TVRetryView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(message).font(.title3).foregroundStyle(.secondary)
            Button("重试", action: retry)
        }
    }
}
