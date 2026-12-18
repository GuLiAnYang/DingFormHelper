import Cocoa

typealias AX = AXUIElement
let organization = (UserDefaults.standard.string(forKey: "FormOrganization") ?? "")
  .trimmingCharacters(in: .whitespacesAndNewlines)
func attr(_ e: AX, _ key: String) -> AnyObject? {
  var v: CFTypeRef?
  AXUIElementCopyAttributeValue(e, key as CFString, &v)
  return v
}
func kids(_ e: AX) -> [AX] { attr(e, "AXChildren") as? [AX] ?? [] }
func role(_ e: AX) -> String { attr(e, "AXRole") as? String ?? "" }
func value(_ e: AX) -> String { attr(e, "AXValue") as? String ?? "" }
func label(_ e: AX) -> String { attr(e, "AXTitle") as? String ?? "" }
func findNodes(_ e: AX, _ depth: Int, _ match: (AX) -> Bool) -> [AX] {
  if match(e) { return [e] }
  if depth <= 0 { return [] }
  return kids(e).flatMap { findNodes($0, depth - 1, match) }
}
func page() -> AX? {
  let apps = NSRunningApplication.runningApplications(
    withBundleIdentifier: "5ZSL2CJU2T.com.dingtalk.mac")
  guard apps.count == 1,
    let win = attr(AXUIElementCreateApplication(apps[0].processIdentifier), "AXFocusedWindow")
  else { return nil }
  let pages = findNodes(win as! AX, 10) {
    role($0) == "AXWebArea" && attr($0, "AXDescription") as? String == "资金使用申请"
  }
  return pages.count == 1 ? pages.first : nil
}
let defaultLabels = ["标题", "是否为战略部署", "付款类型", "是否为关联方", "付款单位"]
let labels = UserDefaults.standard.stringArray(forKey: "FormLabels") ?? defaultLabels
let keys = ["标题", "战略部署", "付款类型", "关联方", "付款单位"]
let hints = ["Title", "请选择", "Payment type", "请选择", "Payment company"]
struct Field {
  let group: AX
  let box: AX
  let text: String
}
func header(_ web: AX) -> [Field]? {
  let groups = Array(kids(web).prefix { role($0) != "AXTable" })
  func strings(_ e: AX) -> [String] { findNodes(e, 4) { role($0) == "AXStaticText" }.map(value) }
  guard labels.count == keys.count, Set(labels).count == keys.count, !organization.isEmpty,
    groups.contains(where: { strings($0).contains(organization) }),
    groups.contains(where: { strings($0).contains("付款明细 Payment detail") })
  else { return nil }
  var result = [Field]()
  for i in labels.indices {
    let matches = groups.indices.filter { strings(groups[$0]).contains(labels[i]) }
    guard matches.count == 1, let j = matches.first, j + 1 < groups.count else { return nil }
    let group = groups[j + 1]
    let boxes = kids(group).filter { role($0) == "AXComboBox" }
    guard boxes.count == 1, let b = boxes.first else { return nil }
    let texts = (i == 0 ? strings(b) : kids(group).filter { role($0) == "AXStaticText" }.map(value))
      .filter { !$0.isEmpty && $0 != hints[i] }
    guard texts.count <= 1 else { return nil }
    result.append(
      Field(group: group, box: b, text: value(b).isEmpty ? texts.first ?? "" : value(b)))
  }
  return result
}
func expanded(_ e: AX) -> Bool { attr(e, "AXExpanded") as? Bool == true }
func options(_ f: Field) -> [AX] {
  kids(f.group).filter { role($0) == "AXGroup" }.flatMap { kids($0) }.filter {
    role($0) == "AXGroup"
  }
}
func optionText(_ e: AX) -> String {
  findNodes(e, 4) { role($0) == "AXStaticText" }.map(value).joined()
}
let columns = ["是否预付", "收款单位名称", "收款单位开户行", "银行账号", "银行行号", "付款方式", "币种", "金额", "付款事由", "数量及单价金额"]
let choices = ["是否预付", "付款方式", "币种"]
struct Form {
  var order: [String]
  var fields: [String: Field]
  var rows: Int
  var entries: [Entry] {
    order.compactMap { key in
      guard let v = fields[key]?.text, !v.isEmpty else { return nil }
      return Entry(name: key, value: v)
    }
  }
}
func form(_ web: AX) -> Form? {
  guard let top = header(web) else { return nil }
  var result = Form(order: keys, fields: Dictionary(uniqueKeysWithValues: zip(keys, top)), rows: 0)
  let all = kids(web)
  let tables = all.filter { role($0) == "AXTable" }
  guard let table = tables.first else { return nil }
  let rows = kids(table).filter { role($0) == "AXRow" }
  guard let first = rows.first else { return nil }
  let names = kids(first).map { optionText($0).replacingOccurrences(of: "*", with: "") }
  guard names == [""] + columns + ["操作"] else { return nil }
  for row in rows.dropFirst() {
    let cells = kids(row)
    guard cells.count == names.count else { return nil }
    if optionText(cells[0]) == "合计" || optionText(cells[0]) == "总计" { continue }
    result.rows += 1
    guard optionText(cells[0]) == String(result.rows) else { return nil }
    for i in 1...columns.count {
      let col = names[i]
      let groups = kids(cells[i])
      guard groups.count == 1, let g = groups.first else { return nil }
      let controls = findNodes(g, 4) {
        ["AXTextField", "AXTextArea", "AXComboBox"].contains(role($0))
      }
      guard controls.count == 1, let box = controls.first else { return nil }
      var text = value(box)
      if choices.contains(col) {
        guard role(box) == "AXComboBox" else { return nil }
        let labels = kids(g).filter { role($0) == "AXStaticText" }.map(value)
        guard labels.count <= 1 else { return nil }
        if text.isEmpty { text = labels.first ?? "" }
        let placeholders = [
          "是否预付": ["Prepaid", "Prepay?", "Advance"],
          "付款方式": [
            "Payment Methods", "Payment method", "Mode of payment", "Payment methods",
            "Payment Method ",
          ], "币种": ["Currency"],
        ]
        if text == "请选择"
          || (placeholders[col] ?? []).contains(where: { $0.lowercased() == text.lowercased() })
        {
          text = ""
        }
      }
      let key = "明细\(result.rows)." + col
      result.order.append(key)
      result.fields[key] = Field(group: g, box: box, text: text)
    }
  }
  let indexes = all.indices.filter {
    role(all[$0]) == "AXGroup" && ["*备注说明", "备注说明"].contains(optionText(all[$0]))
  }
  guard indexes.count == 1, let i = indexes.first, i + 1 < all.count else { return nil }
  let g = all[i + 1]
  let boxes = kids(g).filter { ["AXComboBox", "AXTextArea"].contains(role($0)) }
  guard boxes.count == 1, let b = boxes.first else { return nil }
  result.order.append("备注说明")
  result.fields["备注说明"] = Field(group: g, box: b, text: value(b))
  return result
}
func matches(_ key: String, _ actual: String, _ desired: String) -> Bool {
  if key.hasSuffix(".金额"), let a = Decimal(string: actual), let b = Decimal(string: desired),
    [actual, desired].allSatisfy({
      $0.range(of: "^[0-9]+([.][0-9]+)?$", options: .regularExpression) != nil
    })
  {
    return a == b
  }
  return actual == desired
}
func plan(_ t: Template, _ data: Form) -> [Entry]? {
  let entries = t.fields.filter {
    keys.contains($0.name) || $0.name == "备注说明" || $0.name.hasPrefix("明细")
  }
  let detail = entries.contains { $0.name.hasPrefix("明细") }
  if detail
    && !Set(entries.map { $0.name.components(separatedBy: ".")[0] }.filter { $0.hasPrefix("明细") })
      .isSubset(of: Set((0..<data.rows).map { "明细\($0+1)" }))
  {
    return nil
  }
  for e in entries {
    guard let f = data.fields[e.name] else { return nil }
    if !f.text.isEmpty && !matches(e.name, f.text, e.value) { return nil }
  }
  return data.order.compactMap { key in
    entries.first { $0.name == key && data.fields[key]?.text.isEmpty == true }
  }
}
func popupChoices(_ web: AX, _ f: Field, _ key: String) -> [AX] {
  let local = options(f)
  if !local.isEmpty || !key.hasPrefix("明细") { return local }
  guard let state = form(web), let current = state.fields[key], CFEqual(current.box, f.box),
    current.text.isEmpty, expanded(current.box),
    state.fields.values.filter({ expanded($0.box) }).count == 1
  else { return [] }
  let nodes = kids(web)
  guard let table = nodes.firstIndex(where: { role($0) == "AXTable" }) else { return [] }
  let menus = nodes.dropFirst(table + 1).compactMap { g -> [AX]? in
    guard role(g) == "AXGroup" else { return nil }
    let items = kids(g)
    guard !items.isEmpty,
      items.allSatisfy({ o in
        guard role(o) == "AXGroup", kids(o).map(role) == ["AXStaticText"] else { return false }
        var actions: CFArray?
        AXUIElementCopyActionNames(o, &actions)
        return (actions as? [String] ?? []).contains("AXPress")
      })
    else { return nil }
    return items
  }
  return menus.count == 1 ? menus[0] : []
}
func fill(_ t: Template, _ web: AX, _ pending: [Entry]) -> Int {
  var changed = [Entry]()
  for e in pending {
    guard let current = page(), CFEqual(web, current), let data = form(web),
      let todo = plan(t, data),
      let f = data.fields[e.name]
    else { break }
    if !todo.contains(e) { continue }
    if !expanded(f.box) {
      guard AXUIElementSetAttributeValue(f.box, "AXFocused" as CFString, kCFBooleanTrue) == .success
      else { break }
      Thread.sleep(forTimeInterval: 0.2)
    }
    guard let active = page(), CFEqual(active, web), let fresh = form(web)?.fields[e.name],
      fresh.text.isEmpty, CFEqual(f.box, fresh.box)
    else { break }
    if keys.dropFirst().contains(e.name) || choices.contains(where: { e.name.hasSuffix("." + $0) })
    {
      if !expanded(f.box) && AXUIElementPerformAction(f.box, "AXPress" as CFString) != .success {
        break
      }
      Thread.sleep(forTimeInterval: 0.45)
      guard let now = page(), CFEqual(now, web), expanded(f.box) else { break }
      let opts = popupChoices(web, f, e.name).filter { matches(e.name, optionText($0), e.value) }
      guard opts.count == 1, AXUIElementPerformAction(opts[0], "AXPress" as CFString) == .success
      else { break }
    } else {
      guard
        AXUIElementSetAttributeValue(f.box, "AXValue" as CFString, e.value as CFString) == .success
      else { break }
    }
    Thread.sleep(forTimeInterval: 0.35)
    guard let field = form(web)?.fields[e.name], matches(e.name, field.text, e.value) else { break }
    changed.append(e)
  }
  guard let result = form(web) else { return 0 }
  return changed.filter { matches($0.name, result.fields[$0.name]?.text ?? "", $0.value) }.count
}
