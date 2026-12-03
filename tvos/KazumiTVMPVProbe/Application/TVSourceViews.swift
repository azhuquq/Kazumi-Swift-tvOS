import SwiftUI

struct TVSourcesView: View {
    let subject: BangumiItem
    let rules: TVRulesStore
    let play: (TVPlaybackRequest) -> Void
    @State private var model = TVSourceModel()
    @State private var keyword = ""
    @State private var searchID = 0
    @State private var completedSearch: String?
    @State private var selectedID: String?
    private var selected: TVSourceResult? { model.results.first { $0.id == selectedID } ?? model.results.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("选择播放来源").font(.largeTitle.bold())
                    Text(subject.displayName).font(.title3).foregroundStyle(.secondary)
                }
                Spacer()
                NavigationLink { TVRulesView(store: rules) } label: { Label("管理来源", systemImage: "square.stack.3d.up") }
            }
            HStack(spacing: 28) {
                TextField("来源搜索名称", text: $keyword).onSubmit { searchID += 1 }.disabled(model.loading)
                Button(model.loading ? "搜索中…" : "重新搜索") { searchID += 1 }.disabled(model.loading || keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.focusSection()
            if rules.plugins.isEmpty {
                Text("规则未安装：请先进入“管理来源”安装规则。").font(.title3)
                Spacer()
            } else {
                HStack(alignment: .top, spacing: 36) {
                    ScrollView {
                        LazyVStack(spacing: 20) {
                            ForEach(model.results) { result in
                                Button { selectedID = result.id } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack { Text(result.plugin.name).font(.headline); Spacer(); if result.id == selected?.id { Image(systemName: "checkmark.circle.fill") } }
                                        Text(result.matches.isEmpty ? result.status : "\(result.matches.count) 个匹配结果").font(.caption).lineLimit(2).foregroundStyle(.secondary)
                                    }.frame(width: 270, alignment: .leading).frame(minHeight: 70)
                                }
                            }
                        }.padding(20)
                    }.frame(width: 350).focusSection()
                    ScrollView {
                        if let result = selected {
                            LazyVStack(alignment: .leading, spacing: 28) {
                                HStack { Text(result.plugin.name).font(.title.bold()); Spacer(); Text(result.plugin.version).foregroundStyle(.secondary) }
                                Text("搜索 \(result.plugin.searchMode.rawValue.uppercased())  ·  章节 \(result.plugin.chapterMode.rawValue.uppercased())  ·  直链 / 静态配置解析")
                                    .font(.callout).foregroundStyle(TVStyle.accent)
                                Text(result.status).font(.title3).foregroundStyle(result.matches.isEmpty ? .secondary : .primary)
                                if result.plugin.antiCrawlerConfig.enabled { Label("此规则可能要求验证码，实际响应将单独判断。", systemImage: "lock.shield").font(.callout).foregroundStyle(.orange) }
                                if !result.matches.isEmpty { Text("确认名称与季度后选择条目").font(.callout).foregroundStyle(.secondary) }
                                ForEach(Array(result.matches.enumerated()), id: \.offset) { _, match in
                                    TVSourceMatchRow(subject: subject, plugin: result.plugin, match: match, play: play)
                                }
                            }.padding(30)
                        }
                    }.frame(maxWidth: .infinity).background(TVStyle.panel, in: RoundedRectangle(cornerRadius: 24)).focusSection()
                }
            }
        }.padding(64).background(TVStyle.canvas.ignoresSafeArea())
        .task(id: "\(searchID):\(rules.revision)") {
            let key = "\(searchID):\(rules.revision)"
            guard completedSearch != key else { return }
            if keyword.isEmpty { keyword = subject.displayName }
            TVTrace.log("installed", "load", "count=\(rules.plugins.count) names=\(rules.plugins.map(\.name).joined(separator: ","))")
            await model.search(plugins: rules.plugins, keyword: keyword)
            if !Task.isCancelled { completedSearch = key }
        }
    }
}

private struct TVSourceMatchRow: View {
    let subject: BangumiItem
    let plugin: Plugin
    let match: SearchItem
    let play: (TVPlaybackRequest) -> Void
    @State private var summary = "正在读取集数…"
    var body: some View {
        NavigationLink { TVEpisodesView(subject: subject, plugin: plugin, match: match, play: play) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text(match.name).font(.headline).lineLimit(2); Spacer(); Image(systemName: "chevron.right") }
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }.frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
        }
        .task(id: plugin.id + plugin.version + match.src) {
            summary = "正在读取集数…"
            do {
                let roads = try await TVChapterService.shared.chapters(plugin: plugin, source: match.src)
                guard !Task.isCancelled else { return }
                summary = "\(roads.count) 条线路 · 最多 \(roads.map { $0.data.count }.max() ?? 0) 集（含特别篇）"
            } catch { if !Task.isCancelled { summary = TVRuleFailure.describe(error) } }
        }
    }
}

struct TVEpisodesView: View {
    let subject: BangumiItem
    let plugin: Plugin
    let match: SearchItem
    let play: (TVPlaybackRequest) -> Void
    @State private var roads: [Road] = []
    @State private var selectedRoad = 0
    @State private var selectedEpisode: Int?
    @State private var loading = true
    @State private var error: String?
    @State private var retryID = 0
    @State private var resolving = false
    @State private var resolution: Task<Void, Never>?
    @FocusState private var episodeFocus: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                HStack(alignment: .center, spacing: 32) {
                    TVPosterImage(item: subject).frame(width: 85, height: 130).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 12) {
                        Text(match.name).font(.largeTitle.bold())
                        Text("\(plugin.name) · 选择线路与集数").font(.title3).foregroundStyle(TVStyle.accent)
                    }
                    Spacer()
                    if roads.indices.contains(selectedRoad) { Text("\(roads[selectedRoad].data.count) 集").font(.title3).foregroundStyle(.secondary) }
                }
                if loading { ProgressView("正在加载集数…") }
                if let error {
                    Text(error).font(.title3).foregroundStyle(.orange)
                    if roads.isEmpty { Button("重试") { retryID += 1 } }
                }
                if !roads.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 30) {
                            ForEach(roads.indices, id: \.self) { index in
                                Button {
                                    selectedRoad = index; selectedEpisode = nil; error = nil
                                } label: {
                                    Label(roads[index].name.isEmpty ? "线路 \(index + 1)" : roads[index].name,
                                          systemImage: selectedRoad == index ? "checkmark.circle.fill" : "circle")
                                }.disabled(resolving)
                            }
                        }.padding(20)
                    }.focusSection()
                    if resolving { ProgressView("正在解析媒体地址…") }
                    if roads.indices.contains(selectedRoad) {
                        let road = roads[selectedRoad]
                        if road.data.isEmpty { Text("此线路没有集数。请选择其他线路。") }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 30)], spacing: 30) {
                            ForEach(road.data.indices, id: \.self) { index in
                                Button { resolve(road: road, index: index) } label: {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text(episodeName(road, index)).font(.system(size: 28, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                                        Text(selectedEpisode == index ? "已选择" : "播放此集").font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, minHeight: 85, alignment: .leading).padding(12)
                                }.buttonStyle(.card).focused($episodeFocus, equals: index).disabled(resolving)
                            }
                        }.padding(.vertical, 20).focusSection()
                    }
                }
            }.padding(64)
        }
        .background(TVStyle.canvas.ignoresSafeArea())
        .task(id: retryID) { if roads.isEmpty { await load() } }
        .onAppear { if let selectedEpisode { episodeFocus = selectedEpisode } }
        .onDisappear { resolution?.cancel() }
    }

    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let loaded = try await TVChapterService.shared.chapters(plugin: plugin, source: match.src)
            try Task.checkCancellation()
            roads = loaded
            selectedRoad = 0
            if roads.isEmpty { throw TVMediaError.noEpisodes }
        } catch is CancellationError { }
        catch RuleError.captchaRequired { error = "暂不支持：此来源要求验证码 / 浏览器验证，请返回选择其他来源。" }
        catch { if !Task.isCancelled { self.error = TVRuleFailure.describe(error) } }
    }

    private func episodeName(_ road: Road, _ index: Int) -> String {
        // Upstream Road.data contains URLs; identifier contains display names.
        road.identifier.indices.contains(index) ? road.identifier[index] : "第 \(index + 1) 集"
    }

    private func resolve(road: Road, index: Int) {
        guard road.data.indices.contains(index) else { error = "此集缺少媒体地址。"; return }
        resolving = true; error = nil; selectedEpisode = index
        resolution?.cancel()
        resolution = Task { @MainActor in
            defer { resolving = false }
            do {
                var request = try await TVStaticMediaResolver().resolve(plugin: plugin, raw: road.data[index],
                                                                       title: subject.displayName, episode: episodeName(road, index))
                try Task.checkCancellation()
                request.seriesTitle = subject.displayName
                play(request)
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self.error = TVRuleFailure.describe(error) } }
        }
    }
}

struct TVRulesView: View {
    let store: TVRulesStore
    @State private var catalog: [PluginHTTPItem] = []
    @State private var loading = false
    @State private var installing: String?
    @State private var error: String?
    @State private var importText = ""
    @State private var mirror = RulesRepoClient.currentMirror
    @State private var catalogID = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text("播放来源").font(.largeTitle.bold())
                Text("安装规则不代表该站点可播放。需要 JavaScript、CAPTCHA 或登录的页面暂不支持。")
                    .font(.callout).foregroundStyle(.secondary)
                Text("已安装").font(.title2.bold())
                if store.plugins.isEmpty { Text("尚未安装来源。") }
                ForEach(store.plugins) { plugin in
                    HStack {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(plugin.name).font(.headline)
                            Text("\(plugin.version) · 搜索 \(plugin.searchMode.rawValue) / 集数 \(plugin.chapterMode.rawValue)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("移除") { store.remove(plugin) }
                    }.padding(.vertical, 12)
                }
                if !store.notice.isEmpty { Text(store.notice).foregroundStyle(.cyan) }
                Divider()
                Text("规则目录").font(.title2.bold())
                Picker("仓库连接", selection: $mirror) {
                    ForEach(RulesMirror.allCases, id: \.self) { Text($0.shortTitle).tag($0) }
                }.onChange(of: mirror) { _, value in RulesRepoClient.mirror.withLock { $0 = value }; catalogID += 1 }
                Button("刷新目录") { catalogID += 1 }.disabled(loading)
                if loading { ProgressView("正在加载规则目录…") }
                if let error { Text(error).foregroundStyle(.orange) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 30)], spacing: 30) {
                    ForEach(catalog) { item in
                        Button { install(item) } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item.name).font(.headline)
                                Text(installing == item.id ? "正在安装…" : "\(item.version) · \(item.author)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if item.antiCrawlerEnabled { Text("可能要求网页验证").font(.caption).foregroundStyle(.orange) }
                            }.frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                        }.disabled(installing != nil)
                    }
                }.focusSection()
                Divider()
                Text("导入 Kazumi 规则").font(.title2.bold())
                TextField("JSON 或 kazumi:// 链接", text: $importText)
                Button("导入") { store.importText(importText) }.disabled(importText.isEmpty)
            }.padding(64)
        }
        .task(id: catalogID) {
            loading = true; error = nil
            defer { loading = false }
            do {
                let result = try await PluginCatalogAPI().getPluginList()
                try Task.checkCancellation()
                catalog = result
            } catch { if !Task.isCancelled { self.error = TVRuleFailure.describe(error) } }
        }
    }
    private func install(_ item: PluginHTTPItem) {
        installing = item.id; error = nil
        Task { @MainActor in
            defer { installing = nil }
            do { store.install(try await PluginCatalogAPI().getPlugin(name: item.name)) }
            catch { self.error = TVRuleFailure.describe(error) }
        }
    }
}
