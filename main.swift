import Cocoa
import SwiftUI

struct Entry: Codable, Equatable {
  var name: String
  var value: String
}
struct Template: Codable, Equatable {
  var title: String
  var fields: [Entry]
  var lines: String { fields.map { $0.name + "＝" + encodeLine($0.value) }.joined(separator: "\n") }
  init(title: String, fields: [Entry]) {
    self.title = title
    self.fields = fields
  }
  init?(_ title: String, _ lines: String) {
    self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    fields = []
    guard !self.title.isEmpty else { return nil }
    for row in lines.split(whereSeparator: { $0.isNewline }) {
      let parts = row.split(
        maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == "＝" || $0 == "=" }
      ).map(String.init)
      guard parts.count == 2, !parts.contains(""), !fields.contains(where: { $0.name == parts[0] })
      else { return nil }
      fields.append(Entry(name: parts[0], value: decodeLine(parts[1])))
    }
    if fields.isEmpty { return nil }
  }
}
if CommandLine.arguments.contains("--test") {
  let initial = Template("示例", "标题＝示例")!
  let multi = "一行\n二行＝abc\\n/123"
  precondition(decodeLine(encodeLine(multi)) == multi)
  precondition(matches("明细1.金额", "10.0", "10") && !matches("明细1.银行账号", "0012", "12"))
  precondition(Template(initial.title, initial.lines) == initial)
  precondition(Template("a", "a=1=2")?.fields.first?.value == "1=2")
  precondition(Template("a", "b＝1\nb＝2") == nil && Template("a", "a=") == nil)
  let data = try JSONEncoder().encode([initial, initial])
  let decoded = try JSONDecoder().decode([Template].self, from: data)
  precondition(decoded == [initial, initial])
  print("OK")
  exit(0)
}
struct Helper: View {
  @State var items = LocalTemplates.load() ?? []
  @State var managing = false
  @State var order = [Int]()
  @State var names = [String]()
  @State var failed = false
  @State var selected = 0
  @State var edit = false
  @State var title = ""
  @State var lines = ""
  @State var note = "打开已填申请，点「读取整单」保存含明细和备注的模板。"
  @State var adding = false
  @State var busy = false
  func start(_ new: Bool) {
    adding = new
    title = new ? "" : items[selected].title
    lines = items.isEmpty ? "" : items[selected].lines
    edit = true
  }
  func read() {
    guard AXIsProcessTrusted() else {
      note = "请在系统设置 → 隐私与安全 → 辅助功能中允许填报助手，再点读取整单。"
      let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
      _ = AXIsProcessTrustedWithOptions(options)
      return
    }
    guard !organization.isEmpty else {
      note = "请先在本机设置组织名称，详见 README。"
      return
    }
    guard let w = page(), let data = form(w) else {
      note = "未识别完整表单，请先打开资金使用申请。"
      return
    }
    guard !data.entries.isEmpty else {
      note = "当前表单为空。"
      return
    }
    start(true)
    let t = Template(title: "", fields: data.entries)
    lines = t.lines
    title = data.fields["标题"]?.text ?? ""
    if items.contains(where: { $0.title == title }) { title += "（含明细）" }
  }
  func fillEmpty() {
    guard !busy else { return }
    guard AXIsProcessTrusted() else {
      read()
      return
    }
    guard !organization.isEmpty else {
      note = "请先在本机设置组织名称，详见 README。"
      return
    }
    guard let web = page(), let data = form(web) else {
      note = "未识别完整表单，未写入。"
      return
    }
    guard let todo = plan(items[selected], data) else {
      note = "已有内容与模板不同，或缺少明细行。请核对后再填。"
      return
    }
    guard !todo.isEmpty else {
      note = "模板对应项已有内容，未修改。"
      return
    }
    busy = true
    note = "正在逐项填写并回读，请暂时保持钉钉表单打开。"
    let t = items[selected]
    DispatchQueue.global().async {
      let n = fill(t, web, todo)
      DispatchQueue.main.async {
        busy = false
        if let active = page(), CFEqual(active, web), let current = form(web),
          let first = todo.first(where: {
            !matches($0.name, current.fields[$0.name]?.text ?? "", $0.value)
          })
        {
          note = "回读匹配 \(n)/\(todo.count) 项。请检查「\(first.name)」及后续字段。"
        } else {
          note = "回读匹配 \(n)/\(todo.count) 项。请核对收款信息与金额。"
        }
      }
    }
  }
  func manage() {
    order = Array(items.indices)
    names = items.map(\.title)
    managing = true
  }
  var cleaned: [String] { order.map { names[$0].trimmingCharacters(in: .whitespacesAndNewlines) } }
  var invalid: Bool { cleaned.contains("") || Set(cleaned).count != order.count }
  func applyChanges() {
    guard !invalid else { return }
    let next = zip(order, cleaned).map { index, title in
      var t = items[index]
      t.title = title
      return t
    }
    guard LocalTemplates.load() == items, LocalTemplates.save(next) else {
      failed = true
      return
    }
    selected = order.firstIndex(of: selected) ?? 0
    items = next
    order = []
    names = []
    managing = false
    note = "管理已保存。下次启动默认选中第一项。"
  }
  var manager: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("管理模板").font(.headline)
      Text("直接改名，用箭头排序。第一项为启动默认模板。").foregroundStyle(.secondary)
      ScrollView {
        VStack(spacing: 10) {
          ForEach(order, id: \.self) { i in
            VStack(alignment: .leading, spacing: 6) {
              TextField("模板名称", text: $names[i])
              HStack {
                Text("\(items[i].fields.count) 项" + (order.first == i ? " · 默认" : ""))
                  .foregroundStyle(.secondary)
                Spacer()
                Button("上移") {
                  if let j = order.firstIndex(of: i), j > 0 { order.swapAt(j, j - 1) }
                }.disabled(order.first == i)
                Button("下移") {
                  if let j = order.firstIndex(of: i), j + 1 < order.count { order.swapAt(j, j + 1) }
                }.disabled(order.last == i)
                Button("删除", role: .destructive) { order.removeAll { $0 == i } }
              }.controlSize(.small)
            }.padding(9).background(
              Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
          }
        }
      }
      if invalid { Text("模板名称不能为空或重复。").foregroundStyle(.red) }
      if order.count < items.count {
        Text("保存后将删除 \(items.count-order.count) 个本机模板。取消可恢复。").foregroundStyle(.orange)
      }
      HStack {
        Button("取消") { managing = false }
        Spacer()
        Button("保存更改") { applyChanges() }.disabled(invalid).buttonStyle(.borderedProminent)
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("资金使用申请", systemImage: "doc.on.clipboard").font(.title2.bold())
        Spacer()
        if !managing && !edit && !items.isEmpty { Button("管理") { manage() } }
      }
      if managing {
        manager
      } else if items.isEmpty && !edit && LocalTemplates.load() != nil {
        Text("暂无模板。打开已填好的申请，读取整单创建模板。")
        Button("读取整单") { read() }
        Button("新建模板") { start(true) }
      } else if items.isEmpty && !edit {
        Text("本机模板文件无法读取，请检查文件和权限。")
        Button("重新读取") { items = LocalTemplates.load() ?? [] }
      } else if edit {
        TextField("模板名称", text: $title)
        Text("每行写「字段＝内容」。保留原字段名和行号，备注换行用 \\n。").font(.callout)
        TextEditor(text: $lines).disableAutocorrection(true).font(.body).padding(5).background(
          Color.white.opacity(0.1))
        Text("本机明文保存，含银行账号和金额，请核对后保存。").foregroundStyle(.secondary)
        HStack {
          Button("取消") { edit = false }
          Spacer()
          Button("保存") {
            if let t = Template(title, lines) {
              var next = items
              if adding { next.append(t) } else { next[selected] = t }
              guard LocalTemplates.load() == items, LocalTemplates.save(next) else {
                failed = true
                return
              }
              items = next
              if adding { selected = items.count - 1 }
              edit = false
              note = "模板已保存到本机文件。"
            }
          }.disabled(
            Template(title, lines) == nil
              || items.indices.contains {
                (adding || $0 != selected)
                  && items[$0].title == title.trimmingCharacters(in: .whitespacesAndNewlines)
              })
        }
      } else {
        HStack {
          Picker("", selection: $selected) {
            ForEach(items.indices, id: \.self) { i in Text(items[i].title).tag(i) }
          }.labelsHidden()
          Button("编辑") { start(false) }
          Button("另存") { start(true) }
        }
        ScrollView {
          VStack(spacing: 6) {
            ForEach(items[selected].fields, id: \.name) { f in
              Button {
                NSPasteboard.general.clearContents()
                note =
                  NSPasteboard.general.setString(f.value, forType: .string)
                  ? "已复制「" + f.name + "」，请粘贴或搜索选择。" : "复制失败"
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(f.name).font(.caption).foregroundStyle(.secondary)
                    Text(f.name.hasSuffix(".银行账号") ? "•••• " + String(f.value.suffix(4)) : f.value)
                      .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                  }
                  Spacer()
                  Image(systemName: "doc.on.doc").foregroundStyle(Color.accentColor)
                }.padding(9).background(
                  Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
              }.buttonStyle(.plain)
            }
          }
        }
        Text(note).font(.callout).foregroundStyle(.secondary).frame(minHeight: 42)
        HStack {
          Button("读取整单") { read() }
          Spacer()
          Button(busy ? "填入中…" : "填入空项", action: fillEmpty)
            .buttonStyle(.borderedProminent)
        }
      }
    }.padding(16).frame(width: 330, height: 530).disabled(busy)
      .alert("本机文件保存未确认，请重新打开助手核对。", isPresented: $failed) { Button("好") {} }

  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let menu = NSMenu()
app.mainMenu = menu
for (name, commands) in [
  ("填报助手", [("退出", "terminate:", "q")]),
  (
    "编辑",
    [
      ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
      ("撤销", "undo:", "z"),
    ]
  ),
] {
  let sub = NSMenu(title: name)
  menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
  for (text, action, key) in commands {
    sub.addItem(withTitle: text, action: NSSelectorFromString(action), keyEquivalent: key)
  }
}
let panel = NSWindow(
  contentRect: NSRect(x: 0, y: 0, width: 330, height: 530),
  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
panel.title = "填报助手"
panel.level = .floating
panel.isReleasedWhenClosed = false
panel.contentView = NSHostingView(rootView: Helper())
let area = NSScreen.main!.visibleFrame
panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - 350, y: area.maxY - 50))
class Delegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let delegate = Delegate()
app.delegate = delegate
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
DispatchQueue.main.async {
  panel.makeKeyAndOrderFront(nil)
  app.activate(ignoringOtherApps: true)
}
app.run()
