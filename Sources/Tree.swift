// 채팅 트리: meta.json 의 "parent" 로 부모/자식 묶기(병렬 작업을 한 일감 아래에).
// 목록이 바뀔 때 한 번만 build, 접기·선택이 바뀔 때 flatten(둘 다 순수 함수 — 매 프레임 계산하지 않는다).
import Foundation

struct ChatNode: Equatable {
  let ticket: Ticket
  var children: [ChatNode]
  /// 모든 자손 KEY(집계 표시용: 작업 중·안 읽음)
  var descendants: [String]
  /// 이 묶음에서 가장 최근 활동(정렬용)
  var latest: Date
}

/// 사이드바 한 줄.
struct SideRow: Identifiable, Equatable {
  var id: String { ticket.key }
  let ticket: Ticket
  let depth: Int
  let childCount: Int          // 직계 자식 수
  let descendants: [String]
  let expanded: Bool
}

enum ChatTree {
  /// tickets: 활성(정리 안 된) 채팅. 부모가 목록에 없거나(정리됨·없음) 순환이면 맨 위로.
  /// 정렬: 형제끼리 묶음의 최근 활동 순(자식이 새로 움직이면 부모 묶음이 위로).
  static func build(_ tickets: [Ticket]) -> [ChatNode] {
    let byKey = Dictionary(tickets.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    // 부모가 있고, 거슬러 올라가도 자기 자신으로 돌아오지 않을 때만 자식으로.
    func validParent(_ t: Ticket) -> String? {
      guard !t.parent.isEmpty, t.parent != t.key, byKey[t.parent] != nil else { return nil }
      var seen: Set<String> = [t.key], cur = t.parent
      while let p = byKey[cur] {
        // 자기 자신으로 돌아오면 순환 → 맨 위. 위쪽에서만 도는 순환이면 그 노드들이 맨 위가 되니 붙어도 된다.
        if seen.contains(cur) { return cur == t.key ? nil : t.parent }
        seen.insert(cur)
        guard !p.parent.isEmpty, p.parent != p.key, byKey[p.parent] != nil else { break }
        cur = p.parent
      }
      return t.parent
    }
    var kids: [String: [Ticket]] = [:]
    var roots: [Ticket] = []
    for t in tickets {
      if let p = validParent(t) { kids[p, default: []].append(t) } else { roots.append(t) }
    }
    func node(_ t: Ticket) -> ChatNode {
      let ch = (kids[t.key] ?? []).map(node).sorted(by: order)
      return ChatNode(ticket: t, children: ch,
                      descendants: ch.flatMap { [$0.ticket.key] + $0.descendants },
                      latest: ch.map(\.latest).reduce(t.lastTs, max))
    }
    return roots.map(node).sorted(by: order)
  }

  static func order(_ a: ChatNode, _ b: ChatNode) -> Bool {
    a.latest != b.latest ? a.latest > b.latest : a.ticket.key < b.ticket.key
  }

  /// 접힌 부모의 자식은 숨긴다. reveal(선택된 채팅)의 조상은 접혀 있어도 펼쳐 보인다(저장은 안 함).
  static func flatten(_ nodes: [ChatNode], collapsed: Set<String>, reveal: String? = nil) -> [SideRow] {
    var out: [SideRow] = []
    func walk(_ n: ChatNode, _ depth: Int) {
      let open = !collapsed.contains(n.ticket.key) || (reveal.map { n.descendants.contains($0) } ?? false)
      out.append(SideRow(ticket: n.ticket, depth: depth, childCount: n.children.count, descendants: n.descendants, expanded: open))
      if open { for c in n.children { walk(c, depth + 1) } }
    }
    for n in nodes { walk(n, 0) }
    return out
  }
}
