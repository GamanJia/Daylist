import SwiftUI
import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Events sent directly to the window bypass Carbon's system hot key.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == UInt16(kVK_ANSI_T) &&
           event.modifierFlags.intersection([.command,.option,.control,.shift]) == .option {
            NotificationCenter.default.post(name:quickEntry,object:nil)
            return
        }
        super.sendEvent(event)
    }

    // This accessory app has no application Edit menu.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key=event.charactersIgnoringModifiers?.lowercased(),
           let selector=["a":"selectAll:","c":"copy:","x":"cut:","v":"paste:","z":"undo:"][key],
           let editor=firstResponder as? NSTextView {
            return editor.tryToPerform(NSSelectorFromString(selector),with:self)
        }
        return super.performKeyEquivalent(with:event)
    }
}

private let quickEntry = Notification.Name("Daylist.QuickEntry")

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let state=Desktop()
    private let prefs=UserDefaults.standard
    private var panel: NotePanel!
    private var status: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var clock: Timer?
    private var transient=false
    private var positioning=false
    private var testing = CommandLine.arguments.contains("--test-window")
    private lazy var reminders=RemindersSync(book:book,ui:state)
    private lazy var book: TaskBook = {
        let dir = testing ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            : FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!.appendingPathComponent("Daylist")
        return TaskBook(file:dir.appendingPathComponent("tasks.json"))
    }()
    private var desktopLevel: NSWindow.Level {
        NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow))+1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if testing {
            ["修改论文摘要","整理对照实验结果","晚上散步 30 分钟","回复邮件","整理组会笔记"].forEach { _=book.add($0) }
            if book.items.count == 5 {
                book.toggleStar(book.items[0].id)
                book.toggleDone(book.items[3].id)
                book.toggleDone(book.items[4].id)
            }
        }
        panel=NotePanel(contentRect:NSRect(x:0,y:0,width:334,height:190),styleMask:[.borderless,.nonactivatingPanel],
                        backing:.buffered,defer:false)
        panel.title="今日待办"
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow=true
        panel.hidesOnDeactivate=false
        panel.isReleasedWhenClosed=false
        panel.collectionBehavior=[.canJoinAllSpaces,.stationary,.ignoresCycle]
        panel.animationBehavior = .none
        panel.delegate=self
        state.resized={ [weak self] h in
            DispatchQueue.main.async { self?.resize(to:h) }
        }
        state.menu={ [weak self] in self?.showOptions() }
        state.sync={ [weak self] in self?.syncNow() }
        let host=NSHostingView(rootView:DayView(ui:state,book:book))
        host.sizingOptions=[]
        panel.contentView=host
        place(saved:!testing)
        configureMenu()
        registerShortcut()
        if !testing && CommandLine.arguments.contains("--enable-login") &&
            SMAppService.mainApp.status == .notRegistered { changeLogin() }
        let center=NotificationCenter.default
        for name in [Notification.Name.NSCalendarDayChanged,NSApplication.didChangeScreenParametersNotification,
                     NSNotification.Name.NSSystemTimeZoneDidChange,NSNotification.Name.NSSystemClockDidChange] {
            center.addObserver(self,selector:#selector(refresh),name:name,object:nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(refresh),
                                                         name:NSWorkspace.didWakeNotification,object:nil)
        clock=Timer.scheduledTimer(timeInterval:45,target:self,selector:#selector(tick),userInfo:nil,repeats:true)
        clock?.tolerance=4
        if testing || CommandLine.arguments.contains("--show") { show(front:true) }
        else { show(front:false) }
        if !testing {
            reminders.connect(ask:CommandLine.arguments.contains("--connect-reminders"))
        }
    }

    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        show(front:true)
        return true
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        clock?.invalidate()
        if testing { try? FileManager.default.removeItem(at:book.file.deletingLastPathComponent()) }
    }
    private func registerShortcut() {
        NotificationCenter.default.addObserver(self,selector:#selector(addFromShortcut),name:quickEntry,object:nil)
        var event=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let result=InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
            NotificationCenter.default.post(name:quickEntry,object:nil)
            return noErr
        },1,&event,nil,&eventHandler)
        let id=EventHotKeyID(signature:0x444C5354,id:1)
        guard result == noErr, RegisterEventHotKey(UInt32(kVK_ANSI_T),UInt32(optionKey),id,GetApplicationEventTarget(),0,&hotKey)==noErr
        else {
            state.notice="⌥T 暂不可用，可从菜单栏添加待办。"
            return
        }
    }
    @objc private func tick() {
        book.refresh()
        if book.cloudList != nil && !testing { reminders.reload() }
    }
    @objc private func refresh() {
        tick()
        clamp()
    }
    private func place(saved:Bool) {
        guard let screen=NSScreen.main ?? NSScreen.screens.first else {return}
        let area=screen.visibleFrame
        var point=NSPoint(x:area.maxX-panel.frame.width-24,y:area.maxY-24)
        if saved,let origin=prefs.string(forKey:"topLeft") {
            let p=NSPointFromString(origin)
            if NSScreen.screens.contains(where:{ $0.visibleFrame.contains(NSPoint(x:p.x+50,y:p.y-26)) }) {point=p}
        }
        positioning=true
        panel.setFrameTopLeftPoint(point)
        positioning=false
        clamp()
    }
    private func resize(to height: CGFloat) {
        guard height > 50, abs(panel.frame.height-height)>0.4 else {return}
        let old=panel.frame
        positioning=true
        panel.setFrame(NSRect(x:old.minX,y:old.maxY-height,width:334,height:height),display:true)
        positioning=false
        clamp()
        panel.invalidateShadow()
    }
    private func clamp() {
        guard let screen=panel.screen ?? NSScreen.main else {return}
        let area=screen.visibleFrame.insetBy(dx:8,dy:8)
        let limit=max(90,min(320,floor((area.height-202)/1.6)))
        if state.listLimit != limit { state.listLimit=limit }
        let frame=panel.frame
        let x=max(area.minX,min(area.maxX-frame.width,frame.minX))
        let y=max(area.minY,min(area.maxY-frame.height,frame.minY))
        if abs(frame.minX-x)>0.4 || abs(frame.minY-y)>0.4 {
            positioning=true
            panel.setFrameOrigin(NSPoint(x:x,y:y))
            positioning=false
        }
    }
    func windowDidMove(_ notification: Notification) {
        if !positioning && !testing {
            prefs.set(NSStringFromPoint(NSPoint(x:panel.frame.minX,y:panel.frame.maxY)),forKey:"topLeft")
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        if transient {
            transient=false
            panel.level = state.pinned ? .floating : desktopLevel
        }
    }
    private func show(front:Bool) {
        book.refresh()
        transient=front && !state.pinned
        panel.level = state.pinned || transient ? .floating : desktopLevel
        if front { panel.makeKeyAndOrderFront(nil) }
        else { panel.orderFrontRegardless() }
    }
    @objc private func addFromShortcut() {
        if state.page == .history || state.page == .upcoming { state.page = .list }
        show(front:true)
        state.addRequest+=1
    }

    private func configureMenu() {
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let image=NSImage(systemSymbolName:"checklist", accessibilityDescription:"今日待办")
        image?.isTemplate=true
        status.button?.image=image
        status.button?.toolTip="今日待办"
        let menu=NSMenu()
        menu.delegate=self
        status.menu=menu
    }
    private func showOptions() {
        let menu=NSMenu()
        buildMenu(menu)
        menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }
    func menuNeedsUpdate(_ menu:NSMenu) { buildMenu(menu) }
    private func buildMenu(_ menu:NSMenu) {
        menu.removeAllItems()
        func item(_ title:String,_ selector:Selector,_ checked:Bool=false) {
            let entry=NSMenuItem(title:title,action:selector,keyEquivalent:"")
            entry.target=self
            entry.state=checked ? .on : .off
            menu.addItem(entry)
        }
        item(hotKey != nil ? "添加待办    ⌥T" : "添加待办",#selector(addFromShortcut))
        item("显示清单",#selector(showList))
        item("专注一件",#selector(showFocus),state.page == .focus)
        item("历史记录",#selector(showHistory))
        if !testing {
            menu.addItem(.separator())
            if reminders.enabled {
                item(book.cloudList != nil && state.syncIssue == nil ? "刷新 iCloud 提醒事项" : "重试 iCloud 同步",#selector(syncNow))
                item("切换至本机清单…",#selector(stopSync))
            } else {
                item("启用 iCloud 提醒事项…",#selector(startSync))
            }
        }
        menu.addItem(.separator())
        let group=NSMenuItem(title:"主题",action:nil,keyEquivalent:"")
        let themes=NSMenu()
        for theme in Theme.allCases {
            let option=NSMenuItem(title:theme.rawValue, action:#selector(selectTheme(_:)),keyEquivalent:"")
            option.target=self
            option.state=state.theme==theme ? .on : .off
            themes.addItem(option)
        }
        group.submenu=themes
        menu.addItem(group)
        item("窗口置顶",#selector(togglePin),state.pinned)
        item("移回右上角",#selector(resetPosition))
        if !testing {
            let login=SMAppService.mainApp.status
            item(login == .requiresApproval ? "登录时打开 · 需系统允许…" : "登录时打开",#selector(changeLogin),login == .enabled)
        }
        menu.addItem(.separator())
        if panel.isVisible { item("隐藏便签",#selector(hidePanel)) }
        item("退出今日待办",#selector(quit))
    }
    @objc private func selectTheme(_ item:NSMenuItem) {
        if let theme=Theme(rawValue:item.title) {state.theme=theme}
    }
    @objc private func showList() { state.page = .list; show(front:true) }
    @objc private func showFocus() { state.page = .focus; show(front:true) }
    @objc private func showHistory() { state.page = .history; show(front:true) }
    @objc private func syncNow() {
        if book.cloudList == nil || state.syncIssue != nil { reminders.connect(ask:true) }
        else { reminders.reload() }
    }
    @objc private func startSync() {
        let alert=NSAlert()
        alert.messageText="启用 iCloud 提醒事项？"
        alert.informativeText="将本机新增的待办导入 iCloud 中的 Daylist 清单。此后在这里或其他设备上的修改和删除会同步。应用只读写该清单。"
        alert.addButton(withTitle:"启用同步")
        alert.addButton(withTitle:"取消")
        if alert.runModal() == .alertFirstButtonReturn { syncNow() }
    }
    @objc private func stopSync() {
        let alert=NSAlert()
        alert.messageText="切换至本机清单？"
        alert.informativeText="云端清单保留在「提醒事项」中。这里将显示独立的本机清单，不会删除云端记录。"
        alert.addButton(withTitle:"仅用本机")
        alert.addButton(withTitle:"取消")
        if alert.runModal() == .alertFirstButtonReturn { reminders.stop(); showList() }
    }
    @objc private func togglePin() { state.pinned.toggle(); show(front:state.pinned) }
    @objc private func resetPosition() { prefs.removeObject(forKey:"topLeft"); place(saved:false); show(front:true) }
    @objc private func hidePanel() { panel.orderOut(nil) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func changeLogin() {
        let service=SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch { state.notice="登录项设置未成功。"+error.localizedDescription }
    }
}

@main struct DaylistApp {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--login-status") {
            switch SMAppService.mainApp.status {
            case .enabled: print("enabled")
            case .requiresApproval: print("requiresApproval")
            case .notRegistered: print("notRegistered")
            case .notFound: print("notFound")
            @unknown default: print("unknown")
            }
            return
        }
        let app=NSApplication.shared
        let delegate=AppDelegate()
        app.delegate=delegate
        withExtendedLifetime(delegate) {app.run()}
    }
}
