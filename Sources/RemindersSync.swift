import EventKit
import Foundation

struct SyncIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// EventKit saves to the system's local store and handles iCloud transport.
// Never fetch reminders with an unscoped predicate or use a default account.
@MainActor final class RemindersSync {
    private let book: TaskBook
    private let ui: Desktop
    private let defaults = UserDefaults.standard
    private var store: EKEventStore?
    private var refreshWork: Task<Void,Never>?
    private var generation = 0
    private var connecting = false
    private var listID: String? { defaults.string(forKey:"reminderListID") }
    private(set) var enabled: Bool {
        get { defaults.bool(forKey:"remindersEnabled") }
        set { defaults.set(newValue,forKey:"remindersEnabled") }
    }
    private static let name = "Daylist"

    init(book: TaskBook, ui: Desktop) {
        self.book=book
        self.ui=ui
    }

    func connect(ask: Bool) {
        guard !connecting, !book.readOnly else { return }
        if !ask && !enabled { return }
        connecting=true
        let db=store ?? EKEventStore()
        store=db
        if ask { enabled=true }
        defaults.set("connecting",forKey:"remindersStatus")
        ui.syncBusy=true
        Task {
            defer { connecting=false }
            do {
                if EKEventStore.authorizationStatus(for:.reminder) == .notDetermined && ask {
                    _ = try await db.requestFullAccessToReminders()
                }
                guard enabled else { return }
                try checkPermission()
                let list = try resolveList(db, allowCreate:ask)
                if book.cloudList == nil {
                    try importLocal(into:list,db:db)
                }
                NotificationCenter.default.removeObserver(self,name:.EKEventStoreChanged,object:nil)
                NotificationCenter.default.addObserver(self,selector:#selector(storeChanged),
                    name:.EKEventStoreChanged,object:db)
                reload()
            } catch {
                if enabled { fail(error) }
            }
        }
    }

    func stop() {
        enabled=false
        generation+=1
        refreshWork?.cancel()
        NotificationCenter.default.removeObserver(self,name:.EKEventStoreChanged,object:nil)
        book.returnToLocal()
        ui.syncBusy=false
        ui.syncIssue=nil
        store=nil
        defaults.set("disabled",forKey:"remindersStatus")
    }

    private func checkPermission() throws {
        guard EKEventStore.authorizationStatus(for:.reminder) == .fullAccess else {
            throw SyncIssue("请在「系统设置 → 隐私与安全性 → 提醒事项」允许今日待办访问，然后重试。")
        }
    }

    private func resolveList(_ db: EKEventStore, allowCreate: Bool) throws -> EKCalendar {
        func isICloud(_ source: EKSource) -> Bool {
            source.title.caseInsensitiveCompare("iCloud") == .orderedSame && !source.isDelegate
                && source.sourceType != .local && source.sourceType != .subscribed
        }
        let calendars = db.calendars(for:.reminder).filter {
            $0.allowsContentModifications && !$0.isSubscribed && isICloud($0.source)
        }
        if let saved=listID {
            guard let list=calendars.first(where:{$0.calendarIdentifier==saved}) else {
                throw SyncIssue("找不到原来的 iCloud 清单。请检查「提醒事项」是否开启，恢复后重试。")
            }
            return list
        }
        guard allowCreate else { throw SyncIssue("请从菜单重新连接 iCloud 提醒事项。") }
        let matches = calendars.filter { $0.title == Self.name }
        guard matches.count < 2 else { throw SyncIssue("iCloud 有多个 Daylist 清单，请保留一个同名清单再重试。") }
        let list: EKCalendar
        if let match = matches.first {
            list=match
        } else {
            // Only choose a source that already has a writable reminders list.
            let sources=Dictionary(grouping:calendars,by:{$0.source.sourceIdentifier})
            guard sources.count == 1, let source=calendars.first?.source else {
                throw SyncIssue("未找到唯一可写的 iCloud 提醒事项账户。请确认 Mac 已打开 iCloud「提醒事项」。")
            }
            list=EKCalendar(for:.reminder,eventStore:db)
            list.title=Self.name
            list.source=source
            try db.saveCalendar(list,commit:true)
        }
        defaults.set(list.calendarIdentifier,forKey:"reminderListID")
        return list
    }

    private func importLocal(into list:EKCalendar,db:EKEventStore) throws {
        // Leave tasks.json untouched. Remember IDs so reconnecting cannot
        // resurrect tasks deleted from the cloud or upload the same items twice.
        var imported=Set(defaults.stringArray(forKey:"remindersImported") ?? [])
        let fresh=book.items.filter { !imported.contains($0.id.uuidString) }
        guard !fresh.isEmpty else {return}
        do {
            for task in fresh {
                let item = EKReminder(eventStore:db)
                item.calendar=list
                configure(item,from:nil,to:task)
                try db.save(item,commit:false)
                imported.insert(task.id.uuidString)
            }
            try db.commit()
            defaults.set(Array(imported),forKey:"remindersImported")
        } catch { db.reset(); throw error }
    }

    private func fail(_ error: Error) {
        defaults.set("paused",forKey:"remindersStatus")
        ui.syncIssue=error.localizedDescription
        ui.syncBusy=false
    }

    @objc private func storeChanged() {
        guard enabled else { return }
        scheduleReload()
    }

    private func scheduleReload() {
        generation+=1
        refreshWork?.cancel()
        refreshWork=Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(350))
            guard !Task.isCancelled else {return}
            self?.reload()
        }
    }

    func reload() {
        guard enabled,let db=store else {return}
        do {
            try checkPermission()
            let list=try resolveList(db,allowCreate:false)
            let name=list.title
            generation+=1
            let requested=generation
            let predicate=db.predicateForReminders(in:[list])
            db.fetchReminders(matching:predicate) { [weak self] reminders in
                Task { @MainActor [weak self] in
                    guard let self, enabled, generation==requested else { return }
                    guard let reminders else {
                        fail(SyncIssue("暂时无法读取 iCloud 清单，请稍后重试。"))
                        return
                    }
                    let previous = Dictionary(uniqueKeysWithValues:book.items.compactMap { entry in
                        entry.reminderID.map { ($0,entry.id) }
                    })
                    var seen=Set<String>()
                    let snapshot=reminders.filter {
                        $0.calendar.calendarIdentifier == self.listID && seen.insert($0.calendarItemIdentifier).inserted
                    }.map { self.row($0,existing:previous[$0.calendarItemIdentifier]) }
                     .sorted { $0.created < $1.created }
                    book.loadCloud(snapshot,list:name) { [weak self] old,new in
                        guard let self else { throw SyncIssue("请重新连接 iCloud。") }
                        return try write(old:old,new:new)
                    }
                    ui.syncBusy=false
                    ui.syncIssue=nil
                    defaults.set("connected",forKey:"remindersStatus")
                }
            }
        } catch { fail(error) }
    }

    private func row(_ item: EKReminder, existing: UUID?) -> Todo {
        let completed=item.isCompleted ? (item.completionDate ?? item.lastModifiedDate ?? Date()) : nil
        let rule=item.recurrenceRules?.first
        let daily = rule?.frequency == .daily && rule?.interval == 1
        var dueDay:String?
        if let c=item.dueDateComponents, let y=c.year,let m=c.month,let d=c.day {
            dueDay=String(format:"%04d-%02d-%02d",y,m,d)
        }
        return Todo(id:existing ?? UUID(),title:item.title ?? "",starred:(1...4).contains(item.priority),
                    created:item.creationDate ?? .distantPast, completed:completed,finishedDay:completed.map(Day.key),
                    daily:daily,reminderID:item.calendarItemIdentifier,dueDay:dueDay,
                    otherRecurrence:rule != nil && !daily)
    }

    private func configure(_ reminder:EKReminder,from prior:Todo?,to task:Todo) {
        if prior?.title != task.title {reminder.title=task.title}
        if prior?.starred != task.starred {reminder.priority=task.starred ? 1 : 0}
        if (prior?.repeatsDaily ?? false) != task.repeatsDaily {
            if task.repeatsDaily {
                if reminder.dueDateComponents == nil {
                    let gregorian=Calendar(identifier:.gregorian)
                    var date=gregorian.dateComponents([.year,.month,.day],from:Date())
                    date.calendar=gregorian
                    reminder.startDateComponents=date
                    reminder.dueDateComponents=date
                }
                reminder.recurrenceRules=[EKRecurrenceRule(recurrenceWith:.daily,interval:1,end:nil)]
            } else {
                reminder.recurrenceRules=nil
            }
        }
        if prior?.completed != task.completed {
            if let date=task.completed { reminder.completionDate=date }
            else { reminder.isCompleted=false }
        }
    }

    private func write(old:[Todo],new:[Todo]) throws -> [Todo] {
        guard enabled,let db=store else {throw SyncIssue("iCloud 同步已暂停。")}
        defer { scheduleReload() }
        try checkPermission()
        let list=try resolveList(db,allowCreate:false)
        var result=new
        let byID=Dictionary(uniqueKeysWithValues:old.map { ($0.id,$0) })
        func existing(_ t:Todo) throws -> EKReminder {
            guard let id=t.reminderID, let item=db.calendarItem(withIdentifier:id) as? EKReminder,
                  item.calendar.calendarIdentifier==list.calendarIdentifier else {
                throw SyncIssue("该任务已在其他设备更改，请刷新后再试。")
            }
            return item
        }
        // A UI action changes just one reminder. Never rewrite the whole list.
        if let deleted=old.first(where:{ t in !new.contains(where:{$0.id==t.id}) }) {
            try db.remove(existing(deleted),commit:true)
        } else if let i=new.firstIndex(where:{byID[$0.id] != $0}) {
            let task=new[i], prior=byID[task.id]
            let item:EKReminder
            if let prior { item=try existing(prior) }
            else { item=EKReminder(eventStore:db); item.calendar=list }
            configure(item,from:prior,to:task)
            do { try db.save(item,commit:true) }
            catch { db.reset(); throw error }
            result[i].reminderID=item.calendarItemIdentifier
        }
        return result
    }
}
