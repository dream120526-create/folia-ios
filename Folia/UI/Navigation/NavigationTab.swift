import Foundation

// MARK: - 顶层导航（对齐上游首页入口：推荐 / 曲库 / 搜索 / 歌单 / 收藏 / 最近播放）

public enum NavigationTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case home
    case library
    case search
    case playlists

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return FoliaStrings.home
        case .library: return FoliaStrings.library
        case .search: return FoliaStrings.search
        case .playlists: return FoliaStrings.playlists
        }
    }

    public var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "music.note.list"
        case .search: return "magnifyingglass"
        case .playlists: return "music.note"
        }
    }
}

/// 二级详情路由：歌单 / 歌手 / 专辑 / 收藏 / 最近播放。
public enum DetailRoute: Hashable, Identifiable, Sendable {
    case playlist(PlaylistSummary)
    case artist(ArtistRef)
    case album(AlbumRef)
    case favorites
    case recent

    public var id: String {
        switch self {
        case .playlist(let s): return "playlist:\(s.uid)"
        case .artist(let a): return "artist:\(a.id)"
        case .album(let a): return "album:\(a.id)"
        case .favorites: return "favorites"
        case .recent: return "recent"
        }
    }

    public var title: String {
        switch self {
        case .playlist(let s): return s.name
        case .artist(let a): return a.name
        case .album(let a): return a.name
        case .favorites: return FoliaStrings.favorites
        case .recent: return FoliaStrings.recent
        }
    }
}
