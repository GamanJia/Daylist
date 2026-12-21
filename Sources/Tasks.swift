import Foundation
import Combine

struct Todo: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var starred = false
    var created = Date()
    var completed: Date?
    // Keep the local day of completion even if the user later changes time zones.
    var finishedDay: String?
    // Optional so v1.0's JSON can be opened without a migration.
    var daily: Bool?
    var repeatsDaily: Bool { daily == true }
    var reminderID: String?
    var dueDay: String?
    var otherRecurrence: Bool?
}

enum Day {
    static func key(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year,.month,.day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}

@MainActor final class TaskBook: ObservableObject {
    let file: URL
    @Published private(set) var items = [Todo]()
    @Published private(set) var now: Date
    @Published var error: String?
    @Published private(set) var readOnly = false
    @Published private(set) var cloudList: String?
    private var localItems = [Todo]()
    typealias WriteCloud = ([Todo], [Todo]) throws -> [Todo]
    private var writeCloud: WriteCloud?

    var pending: [Todo] {
        let today = Day.key(now)
        return items.filter { $0.completed == nil && ($0.dueDay ?? today) <= today }
            .sorted { $0.starred && !$1.starred }
    }
    var upcoming: [Todo] {
        let today = Day.key(now)
        return items.filter { $0.completed == nil && ($0.dueDay ?? today) > today }
            .sorted { ($0.dueDay ?? "") < ($1.dueDay ?? "") }
    }
    var finished: [Todo] {
        let key = Day.key(now)
        return items.filter { $0.finishedDay == key }.sorted {
            ($0.completed ?? .distantPast) > ($1.completed ?? .distantPast)
        }
    }
    var archive: [(day: String, entries: [Todo])] {
        let key = Day.key(now)
        let previous = items.filter { $0.finishedDay != nil && $0.finishedDay != key }
        return Dictionary(grouping:previous) { $0.finishedDay! }
            .map { ($0.key,$0.value) }.sorted { $0.0 > $1.0 }
    }

    init(file: URL, now: Date = Date()) {
        self.file = file
        self.now = now
        do {
            let data = try Data(contentsOf:file)
            let decoded = try JSONDecoder().decode([Todo].self,from:data)
            guard Set(decoded.map(\.id)).count == decoded.count,
                  decoded.allSatisfy({ ($0.completed == nil) == ($0.finishedDay == nil) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            items = decoded
            rollLocalSeries()
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            // A new list stays empty until the user adds the first task.
        } catch {
            readOnly = true
            self.error = "待办文件无法读取，已暂停写入以保护原文件。\n" + error.localizedDescription
        }
    }

    func refresh(_ date: Date = Date()) {
        if Day.key(date) != Day.key(now) { now = date }
        rollLocalSeries()
    }

    // Local series have one active row. Archive just the actual completion,
    // even after many missed days. EventKit owns this step in iCloud mode.
    private func rollLocalSeries() {
        guard writeCloud == nil, !readOnly else { return }
        let key = Day.key(now)
        let due = items.indices.filter {
            items[$0].repeatsDaily && (items[$0].finishedDay ?? key) < key
        }
        guard !due.isEmpty else { return }
        var candidate = items
        for i in due {
            var history = candidate[i]
            history.id = UUID()
            history.daily = nil
            candidate.append(history)
            candidate[i].completed = nil
            candidate[i].finishedDay = nil
        }
        save(candidate)
    }

    func loadCloud(_ rows: [Todo], list: String, writer: @escaping WriteCloud) {
        guard !readOnly else { return }
        if writeCloud == nil { localItems = items }
        writeCloud = writer
        if cloudList != list { cloudList = list }
        if rows != items { items = rows }
    }

    func returnToLocal() {
        guard writeCloud != nil else { return }
        writeCloud = nil
        cloudList = nil
        items = localItems
        localItems = []
        error = nil
        refresh()
    }

    @discardableResult private func save(_ candidate: [Todo]) -> Bool {
        guard !readOnly else { return false }
        do {
            if let writeCloud {
                items = try writeCloud(items, candidate)
                self.error = nil
                return true
            }
            let manager = FileManager.default
            try manager.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(candidate).write(to:file,options:.atomic)
            items = candidate
            self.error = nil
            return true
        } catch {
            self.error = "未能保存更改。\n"+error.localizedDescription
            return false
        }
    }

    @discardableResult func add(_ title: String, daily: Bool = false) -> Bool {
        let title = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        return save(items + [Todo(title:title,daily:daily ? true : nil)])
    }
    @discardableResult private func change(_ id: UUID, body: (inout Todo) -> Void) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        var copy = items
        body(&copy[i])
        return save(copy)
    }
    @discardableResult func rename(_ id: UUID, _ title: String, daily: Bool? = nil) -> Bool {
        let title = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        return change(id) {
            $0.title = title
            if let daily, $0.otherRecurrence != true { $0.daily = daily ? true : nil }
        }
    }
    func toggleDaily(_ id: UUID) {
        change(id) { if $0.otherRecurrence != true { $0.daily = $0.repeatsDaily ? nil : true } }
    }
    func toggleStar(_ id: UUID) { change(id) { $0.starred.toggle() } }
    func toggleDone(_ id: UUID, at date: Date = Date()) {
        refresh(date)
        change(id) { entry in
            entry.completed = entry.completed == nil ? date : nil
            entry.finishedDay = entry.completed.map(Day.key)
        }
    }
    func remove(_ id: UUID) { _ = save(items.filter { $0.id != id }) }
}
