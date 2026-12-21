import SwiftUI

enum Page { case list, focus, history, upcoming }

@MainActor final class Desktop: ObservableObject {
    @Published var theme = Theme(rawValue:UserDefaults.standard.string(forKey:"theme") ?? "") ?? .white {
        didSet { UserDefaults.standard.set(theme.rawValue,forKey:"theme") }
    }
    @Published var page: Page = UserDefaults.standard.bool(forKey:"focus") ? .focus : .list {
        didSet {
            if page == .list || page == .focus { UserDefaults.standard.set(page == .focus,forKey:"focus") }
        }
    }
    @Published var pinned = UserDefaults.standard.bool(forKey:"pinned") {
        didSet { UserDefaults.standard.set(pinned,forKey:"pinned") }
    }
    @Published var addRequest = 0
    @Published var listLimit: CGFloat = 300
    @Published var notice: String?
    @Published var syncBusy=false
    @Published var syncIssue:String?
    var sync: () -> Void = {}
    var resized: (CGFloat) -> Void = { _ in }
    var menu: () -> Void = {}
}

struct FrostedSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let surface=NSVisualEffectView()
        surface.blendingMode = .behindWindow
        surface.material = .underWindowBackground
        surface.state = .active
        surface.appearance = NSAppearance(named:.aqua)
        return surface
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct WindowGrip: NSViewRepresentable {
    final class Grip: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with:event) }
    }
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ nsView: Grip, context: Context) {}
}

// Keep the top and the quick-entry line accessible when the list becomes long.
struct LimitedRows<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder var content: () -> Content
    @State private var height: CGFloat = 45
    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing:0) { content() }.frame(maxWidth:.infinity)
                .fixedSize(horizontal:false,vertical:true)
                .onGeometryChange(for:CGFloat.self) { ceil($0.size.height) } action: { height=$0 }
        }.scrollBounceBehavior(.basedOnSize)
            .frame(height:min(limit,height))
    }
}

struct DayView: View {
    @ObservedObject var ui: Desktop
    @ObservedObject var book: TaskBook
    @State private var expanded=false
    @State private var draft=""
    @State private var draftDaily=false
    @State private var editDaily=false
    @State private var editing: UUID?
    @State private var editText=""
    @State private var confirming: UUID?
    @State private var selected: UUID?
    @FocusState private var field: Field?
    enum Field: Hashable { case add, edit }
    private var t: Theme { ui.theme }
    private var todayCount: Int { book.pending.count + book.finished.count }

    var body: some View {
        VStack(spacing:0) {
            if let issue=ui.syncIssue {
                HStack {
                    Text(issue).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button("重试",action:ui.sync).foregroundStyle(t.accent)
                }.padding(.vertical,10)
                DividerLine(theme:t)
            }
            if let message=book.error ?? ui.notice {
                HStack {
                    Text(message).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    if !book.readOnly {
                        symbol("xmark","关闭提示") { book.error=nil; ui.notice=nil }
                    }
                }.padding(.vertical,10)
                DividerLine(theme:t)
            }
            Group {
                switch ui.page {
                case .list: list
                case .focus: focus
                case .history: history
                case .upcoming: upcoming
                }
            }
            .disabled(ui.syncBusy)
        }
        .foregroundStyle(t.ink).buttonStyle(.plain).tint(t.accent)
        .padding(.horizontal,18).frame(width:334)
        .fixedSize(horizontal:false,vertical:true)
        .background { if t == .glass { FrostedSurface() }; t.base }
        .clipShape(t.shape)
        .overlay(t.shape.strokeBorder(t.border,lineWidth:1).allowsHitTesting(false))
        .environment(\.colorScheme,t == .carbon ? .dark : .light)
        .onGeometryChange(for:CGFloat.self) { ceil($0.size.height) } action: { ui.resized($0) }
        .onChange(of:ui.addRequest) {
            cancelEditing()
            DispatchQueue.main.async { field = .add }
        }
        .onChange(of:ui.page) { cancelEditing() }
        .onChange(of:book.now) { expanded=false; selected=nil }
        .onExitCommand {
            if editing != nil { cancelEditing() }
            else if field != nil { field=nil }
            else if ui.page == .history || ui.page == .upcoming { ui.page = .list }
            else { NSApp.keyWindow?.resignKey() }
        }
    }

    private func symbol(_ name:String,_ label:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:name).font(.system(size:15,weight:.medium))
                .frame(width:24,height:30).contentShape(Rectangle()).foregroundStyle(t.quiet)
        }.accessibilityLabel(label).help(label)
    }
    private var settings: some View {
        symbol("ellipsis","更多选项",action:ui.menu)
    }
    private var list: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                DayHeading(theme:t,date:book.now,done:book.finished.count,count:todayCount)
                    .overlay(WindowGrip())
                symbol("scope","专注一件") { selected=nil; ui.page = .focus }
                settings
            }.padding(.vertical,14)
            DividerLine(theme:t,top:true)
            LimitedRows(limit:ui.listLimit) {
                if book.pending.isEmpty {
                    empty(todayCount == 0 ? "今天想做什么？" : "今天的事都做完了")
                } else {
                    rows(book.pending)
                }
            }
            composer
            DividerLine(theme:t)
            HStack(spacing:0) {
                Button { expanded.toggle() } label: {
                    HStack(spacing:7) {
                        Image(systemName:expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size:10,weight:.medium)).frame(width:20)
                        Text("已完成 \(book.finished.count) 项").font(.system(size:12))
                    }.frame(height:38).contentShape(Rectangle())
                }.disabled(book.finished.isEmpty)
                Spacer()
                if let name=book.cloudList {
                    Button(action:ui.sync) {
                        Image(systemName:ui.syncIssue == nil ? "icloud" : "exclamationmark.icloud")
                            .font(.system(size:13)).frame(width:26,height:26)
                    }.help("刷新 iCloud 提醒事项 · "+name).accessibilityLabel("刷新 iCloud 提醒事项 · "+name)
                }
                if ui.pinned {
                    Image(systemName:"pin.fill").font(.system(size:11)).help("窗口已置顶")
                }
                if !book.upcoming.isEmpty {
                    Button("之后") { ui.page = .upcoming }.font(.system(size:12)).padding(.leading,10)
                }
                if !book.archive.isEmpty {
                    Button("历史记录") { ui.page = .history }.font(.system(size:12)).padding(.leading,10)
                }
            }.foregroundStyle(t.quiet).frame(height:43)
            if expanded && !book.finished.isEmpty {
                LimitedRows(limit:min(ui.listLimit * 0.6,170)) { rows(book.finished) }
                    .padding(.bottom,10)
            }
        }
    }

    private func empty(_ text:String) -> some View {
        Text(text).font(.system(size:14)).foregroundStyle(t.quiet)
            .frame(maxWidth:.infinity,minHeight:57,alignment:.leading)
            .padding(.leading,4)
    }
    private func rows(_ data:[Todo]) -> some View {
        ForEach(data) { item in
            if item.id != data.first?.id {
                DividerLine(theme:t).padding(.leading,t == .paper ? 0 : 31)
            }
            row(item)
        }
    }
    @ViewBuilder private func row(_ task:Todo) -> some View {
        if confirming == task.id {
            HStack {
                Text(task.repeatsDaily ? "删除这项每日待办？" : "删除这条待办？").font(.system(size:14))
                Spacer()
                Button("取消") { cancelEditing() }
                Button("删除") { book.remove(task.id); cancelEditing() }.foregroundStyle(Color.red)
                    .padding(.leading,8)
            }.frame(height:43)
        } else if editing == task.id {
            HStack(spacing:8) {
                TextField("待办内容",text:$editText)
                    .font(t.font).textFieldStyle(.plain).focused($field,equals:.edit)
                    .onSubmit { saveEdit(task.id) }
                if task.otherRecurrence != true && task.completed == nil {
                    repeatButton($editDaily)
                }
                symbol("trash","删除") { confirming=task.id }
                symbol("xmark","取消编辑") { cancelEditing() }
                symbol("checkmark","保存修改") { saveEdit(task.id) }
            }.frame(height:43)
        } else {
            TaskLabel(theme:t,title:task.title,starred:task.starred,completed:task.completed != nil,daily:task.repeatsDaily,
                      onCheck:{ book.toggleDone(task.id) },
                      onEdit:{ beginEditing(task) },
                      onStar:{ book.toggleStar(task.id) })
            .contextMenu {
                Button(task.completed == nil ? "完成" : "恢复到今天") { book.toggleDone(task.id) }
                if task.completed == nil {
                    Button(task.starred ? "取消星标" : "加星置顶") { book.toggleStar(task.id) }
                    if task.otherRecurrence != true {
                        Button(task.repeatsDaily ? "停止每天重复" : "每天重复") { book.toggleDaily(task.id) }
                    }
                    if ui.page != .upcoming {
                        Button("专注这一件") { selected=task.id; ui.page = .focus }
                    }
                }
                Button("修改内容") { beginEditing(task) }
                Divider()
                Button("删除…",role:.destructive) { confirming=task.id }
            }
        }
    }
    private func beginEditing(_ task:Todo) {
        editText=task.title
        editDaily=task.repeatsDaily
        editing=task.id
        confirming=nil
        DispatchQueue.main.async { field = .edit }
    }
    private func saveEdit(_ id:UUID) { if book.rename(id,editText,daily:editDaily) { cancelEditing() } }
    private func cancelEditing() { editing=nil; confirming=nil; field=nil }

    private func repeatButton(_ flag:Binding<Bool>) -> some View {
        Button { flag.wrappedValue.toggle() } label: {
            HStack(spacing:4) {
                Image(systemName:"repeat").font(.system(size:13,weight:.medium))
                if flag.wrappedValue { Text("每天").font(.system(size:12,weight:.medium)) }
            }
            .padding(.horizontal,6).frame(height:25)
            .foregroundStyle(flag.wrappedValue ? t.accent : t.quiet)
            .background(t.accent.opacity(flag.wrappedValue ? 0.1 : 0),in:Capsule())
            .contentShape(Rectangle())
        }.accessibilityLabel(flag.wrappedValue ? "停止每天重复" : "每天重复")
            .help(flag.wrappedValue ? "已设为每天重复，点击取消" : "每天重复")
    }

    private var composer: some View {
        HStack(spacing:7) {
            Button(action:add) {
                Image(systemName:"plus").font(.system(size:16)).frame(width:24,height:30)
                    .foregroundStyle(t.accent).contentShape(Rectangle())
            }.accessibilityLabel("添加待办")
            TextField("",text:$draft,prompt:Text("添加待办").foregroundColor(t.quiet))
                .textFieldStyle(.plain).font(.system(size:14)).focused($field,equals:.add)
                .accessibilityLabel("新的待办")
                .onSubmit(add)
            repeatButton($draftDaily)
            if !draft.isEmpty { symbol("return","保存待办",action:add) }
        }.frame(height:43).disabled(book.readOnly)
    }
    private func add() {
        if book.add(draft,daily:draftDaily) { draft=""; draftDaily=false }
        field = .add
    }
    private var focus: some View {
        let data=book.pending
        let i=data.firstIndex(where: { $0.id == selected }) ?? 0
        return VStack(spacing:0) {
            HStack(spacing:5) {
                HStack(spacing:6) {
                    Image(systemName:"scope").font(.system(size:14))
                    Text("现在做").font(.system(size:14,weight:.semibold))
                    Spacer()
                }.foregroundStyle(t.accent).overlay(WindowGrip())
                if data.count>1 {
                    symbol("chevron.left","上一件") { selected=data[(i+data.count-1)%data.count].id }
                    Text("\(i+1) / \(data.count)").font(.system(size:12)).monospacedDigit().foregroundStyle(t.quiet)
                    symbol("chevron.right","下一件") { selected=data[(i+1)%data.count].id }
                }
                symbol("list.bullet","返回清单") { ui.page = .list }
                settings
            }.padding(.top,10)
            if data.isEmpty { empty("暂无待办") }
            else {
                HStack(spacing:10) {
                    Button {
                        let next=data.count>1 ? data[(i+1)%data.count].id : nil
                        book.toggleDone(data[i].id)
                        selected=next
                    } label: {
                        Image(systemName:t.mark).font(.system(size:21)).foregroundStyle(t.accent)
                    }.accessibilityLabel("完成，"+data[i].title)
                    Text(data[i].title).font(.system(size:19,weight:.medium)).lineLimit(4)
                        .fixedSize(horizontal:false,vertical:true).help(data[i].title)
                    if data[i].repeatsDaily { Image(systemName:"repeat").foregroundStyle(t.accent).help("每天重复") }
                    Spacer(minLength:0)
                }.padding(.vertical,16)
            }
            DividerLine(theme:t)
            composer
        }
    }
    private var upcoming: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                symbol("chevron.left","返回清单") { ui.page = .list }
                Text("之后").font(.system(size:17,weight:.semibold))
                    .frame(maxWidth:.infinity,alignment:.leading).overlay(WindowGrip())
                settings
            }.padding(.vertical,12)
            DividerLine(theme:t)
            LimitedRows(limit:ui.listLimit+70) {
                if book.upcoming.isEmpty { empty("暂无之后的待办") }
                ForEach(book.upcoming) { item in
                    Text(item.dueDay ?? "").font(.system(size:12)).foregroundStyle(t.quiet)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
                    row(item)
                }
            }.padding(.bottom,12)
        }
    }
    private var history: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                symbol("chevron.left","返回清单") { ui.page = .list }
                Text("历史记录").font(.system(size:17,weight:.semibold))
                    .frame(maxWidth:.infinity,alignment:.leading).overlay(WindowGrip())
                settings
            }.padding(.vertical,12)
            DividerLine(theme:t)
            LimitedRows(limit:ui.listLimit+70) {
                if book.archive.isEmpty { empty("还没有历史记录") }
                ForEach(book.archive,id:\.day) { group in
                    Text(group.day).foregroundStyle(t.quiet).font(.system(size:12,weight:.medium))
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.top,14)
                    rows(group.entries)
                }
            }.padding(.bottom,12)
        }
    }
}
