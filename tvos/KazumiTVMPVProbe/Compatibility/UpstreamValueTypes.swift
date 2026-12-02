// tvOS compatibility value types, copied without logic changes from upstream.
// CollectType: App/State/LibraryStore.swift; BangumiEpisode: Features/Info/InfoController.swift.
// Kept here to avoid importing LibraryStore/AppEnvironment and InfoController/CAPTCHA.
import Foundation

enum CollectType: Int, Codable, CaseIterable, Sendable, Identifiable {
    case none = 0
    case watching = 1
    case wish = 2
    case onHold = 3
    case watched = 4
    case dropped = 5

    var id: Int { rawValue }

    /// 可选的收藏状态（排除「未收藏」）。
    static var enabledCases: [CollectType] { [.watching, .wish, .onHold, .watched, .dropped] }

    /// 收藏状态名，对应 lib/modules/collect/collect_type.dart 的 CollectType.label。
    /// 收藏库卡片、收藏库筛选栏用的是这一套（未收藏 / 在看 / 想看 / 搁置 / 看过 / 抛弃）。
    var title: String {
        switch self {
        case .none: String(localized: "未收藏")
        case .watching: String(localized: "在看")
        case .wish: String(localized: "想看")
        case .onHold: String(localized: "搁置")
        case .watched: String(localized: "看过")
        case .dropped: String(localized: "抛弃")
        }
    }

    /// 详情页追番按钮与下拉菜单的文案，对应
    /// lib/bean/widget/collect_button.dart 的 getTypeStringByInt：
    /// 未追 / 在看 / 想看 / 搁置 / 看过 / 抛弃。
    ///
    /// 与 [title] 只差「未追」这一档：按钮上的未收藏状态叫「未追」，
    /// 收藏库里的分类仍叫「未收藏」，两处不要混用。
    /// 追番状态的图标，1:1 翻自原版 `lib/bean/widget/collect_button.dart:83-97`
    /// 的 `getIconByInt`（Material → SF Symbols）：
    /// 在看 heart.fill、想看 star.fill、搁置 hourglass、看过 checkmark、
    /// 抛弃 heart.slash.fill、未收藏 heart。
    var statusSymbol: String {
        switch self {
        case .watching: "heart.fill"
        case .wish: "star.fill"
        case .onHold: "hourglass"
        case .watched: "checkmark"
        case .dropped: "heart.slash.fill"
        case .none: "heart"
        }
    }

    var buttonTitle: String {
        switch self {
        case .none: String(localized: "未追")
        case .watching: String(localized: "在看")
        case .wish: String(localized: "想看")
        case .onHold: String(localized: "搁置")
        case .watched: String(localized: "看过")
        case .dropped: String(localized: "抛弃")
        }
    }

    /// 对应 collect_type_mapper.dart 的 toBangumiCollectionType：
    /// Bangumi 的收藏类型编号与本地编号不同（本地 1=在看，Bangumi 3=在看）。
    /// 写回收藏状态时要用这一套。
    var bangumiCollectionType: Int? {
        switch self {
        case .none: nil
        case .watching: 3
        case .wish: 1
        case .onHold: 4
        case .watched: 2
        case .dropped: 5
        }
    }

}

struct BangumiEpisode: Identifiable, Hashable, Sendable {
    var id: Int
    var sort: Double
    /// 当季话数（Bangumi 的 `ep`）。
    ///
    /// 第二季之后的 `sort` 会接着上一季往下数（第三季第 1 集 sort = 49），
    /// 而播放器里的集号是「这一季的第几集」。所以认集必须先用 `ep`，
    /// 拿不到再用绝对话数 —— 原版 `bangumi_episode_matcher.dart` 就是这条规矩。
    var ep: Double
    /// 单集类型：0 = 本篇，1 = 特别篇，2 = OP，3 = ED 等。
    var type: Int
    var name: String
    var nameCn: String
    var airdate: String

    /// 与 Dart 版 EpisodeItem.displayName 一致：中文名优先。
    var displayName: String {
        let translated = nameCn.trimmingCharacters(in: .whitespacesAndNewlines)
        if !translated.isEmpty { return translated }
        let original = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return original.isEmpty ? String(localized: "第 \(String(describing: Int(sort))) 集") : original
    }

    static func fromJSON(_ json: JSONValue) -> BangumiEpisode {
        BangumiEpisode(
            id: json["id"].intValue ?? 0,
            sort: json["sort"].doubleValue ?? 0,
            ep: json["ep"].doubleValue ?? 0,
            type: json["type"].intValue ?? 0,
            name: json["name"].stringValue ?? "",
            nameCn: json["name_cn"].stringValue ?? "",
            airdate: json["airdate"].stringValue ?? ""
        )
    }
}
