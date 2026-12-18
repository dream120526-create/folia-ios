import Foundation
import CoreGraphics

// MARK: - DOM 镜像树
//
// 上游模组视觉层使用 DOM 语义（document.createElement / style.cssText / textContent，见
// mods/sample-aurora-visualizer/client.mjs）。JS 侧 DOM 操作通过桥接回调同步到本镜像树；
// 原生渲染器按镜像树绘制（CSS 子集，决议见 docs/reports/mods-sync-theme.md）。

final class MirrorNode: @unchecked Sendable {
    static private(set) var nextId = 1
    static func allocateId() -> Int {
        defer { nextId += 1 }
        return nextId
    }

    let id: Int
    let tag: String
    var children: [MirrorNode] = []
    weak var parent: MirrorNode?
    var text: String?
    var style: [String: String] = [:]
    var attributes: [String: String] = [:]
    var classes: Set<String> = []

    init(tag: String) {
        self.id = Self.allocateId()
        self.tag = tag
    }

    var isTextNode: Bool { tag == "#text" }
}

/// 镜像树：节点表 + 父子关系；所有变更经桥接 op 进入
final class MirrorTree: @unchecked Sendable {
    let root: MirrorNode
    private var nodes: [Int: MirrorNode] = [:]

    init() {
        root = MirrorNode(tag: "#root")
        nodes[root.id] = root
    }

    func makeNode(tag: String) -> MirrorNode {
        let node = MirrorNode(tag: tag)
        nodes[node.id] = node
        return node
    }

    func node(_ id: Int) -> MirrorNode? { nodes[id] }

    func append(childId: Int, to parentId: Int) {
        guard let child = nodes[childId], let parent = nodes[parentId] else { return }
        child.parent?.children.removeAll { $0.id == childId }
        parent.children.append(child)
        child.parent = parent
    }

    func remove(childId: Int) {
        guard let child = nodes[childId] else { return }
        child.parent?.children.removeAll { $0.id == childId }
        child.parent = nil
    }

    func removeChildren(of parentId: Int) {
        guard let parent = nodes[parentId] else { return }
        parent.children.forEach { $0.parent = nil }
        parent.children.removeAll()
    }

    func setText(_ id: Int, _ text: String?) {
        nodes[id]?.text = text
    }

    func setStyle(_ id: Int, property: String, value: String) {
        nodes[id]?.style[property] = value
    }

    func setAttribute(_ id: Int, name: String, value: String) {
        nodes[id]?.attributes[name] = value
    }

    func addClass(_ id: Int, _ cls: String) {
        nodes[id]?.classes.insert(cls)
    }

    func removeClass(_ id: Int, _ cls: String) {
        nodes[id]?.classes.remove(cls)
    }

    /// 渲染期遍历（深度优先）
    func walk(_ body: (MirrorNode) -> Void) {
        func visit(_ node: MirrorNode) {
            body(node)
            node.children.forEach(visit)
        }
        visit(root)
    }
}
