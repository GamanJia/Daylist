import SwiftUI

extension Color {
    init(hex n: Int) {
        self.init(.sRGB, red: Double(n >> 16 & 255)/255, green: Double(n >> 8 & 255)/255, blue: Double(n & 255)/255)
    }
}

enum Theme: String, CaseIterable, Identifiable {
    case white = "素白", glass = "雾玻璃", carbon = "石墨", paper = "手帐"
    var id: String { rawValue }
    var radius: CGFloat { self == .paper ? 12 : (self == .glass ? 25 : 19) }
    var base: Color {
        switch self {
        case .white: return Color(hex: 0xFEFEFF)
        case .glass: return Color(hex: 0xE8F6FF).opacity(0.56)
        case .carbon: return Color(hex: 0x1D1F23)
        case .paper: return Color(hex: 0xFEF8E8)
        }
    }
    var ink: Color {
        switch self {
        case .white: return Color(hex: 0x1C2029)
        case .glass: return Color(hex: 0x142940)
        case .carbon: return Color(hex: 0xF3F5F6)
        case .paper: return Color(hex: 0x3F3026)
        }
    }
    var accent: Color {
        switch self {
        case .white: return Color(hex: 0x2661E9)
        case .glass: return Color(hex: 0x205983)
        case .carbon: return Color(hex: 0xC3EE80)
        case .paper: return Color(hex: 0xB54E34)
        }
    }
    var quiet: Color { ink.opacity(self == .glass ? 0.73 : 0.64) }
    var rule: Color { ink.opacity(self == .paper ? 0.18 : 0.105) }
    var star: Color { self == .white ? Color(hex: 0xF2A216) : accent }
    var font: Font { self == .paper ? .custom("Songti SC",size:16).weight(.medium) : .system(size:15) }
    var mark: String { self == .paper || self == .carbon ? "square" : "circle" }
    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius,style: .continuous) }
    var border: Color { self == .glass ? .white.opacity(0.75) : ink.opacity(0.10) }
}

struct DayHeading: View {
    let theme: Theme
    let date: Date
    let done: Int
    let count: Int
    private var ratio: CGFloat { count > 0 ? CGFloat(done) / CGFloat(count) : 0 }
    private var pairing: String { "\(done)/\(count)" }
    private var calendar: Calendar { Calendar(identifier: .gregorian) }
    private var month: Int { calendar.component(.month,from:date) }
    private var day: Int { calendar.component(.day,from:date) }
    private var weekday: String { "周" + String(Array("日一二三四五六")[calendar.component(.weekday,from:date)-1]) }
    var body: some View {
        HStack(spacing:10) {
            switch theme {
            case .white:
                VStack(alignment:.leading,spacing:3) {
                    Text("今天").font(.system(size:25,weight:.bold))
                    Text("\(month)月\(day)日   \(weekday)").font(.system(size:12.5,weight:.medium)).foregroundStyle(theme.quiet)
                }
                Spacer()
                HStack(spacing:6) {
                    ZStack {
                        Circle().stroke(theme.accent.opacity(0.13),lineWidth:3)
                        Circle().trim(from:0,to:ratio).stroke(theme.accent,style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
                    }.frame(width:16,height:16)
                    Text(pairing).font(.system(size:14,weight:.semibold,design:.rounded))
                }.foregroundStyle(theme.accent)
            case .glass:
                Text(String(format:"%02d",day)).font(.system(size:44,weight:.medium,design:.rounded)).tracking(-1.2)
                VStack(alignment:.leading,spacing:3) {
                    Text("\(month)月 · \(weekday)").font(.system(size:13,weight:.medium))
                    Text("今日待办").font(.system(size:12)).foregroundStyle(theme.quiet)
                }
                Spacer()
                Text(pairing).font(.system(size:14,weight:.medium,design:.rounded))
                    .padding(.horizontal,10).padding(.vertical,5).background(.white.opacity(0.40),in: Capsule())
            case .carbon:
                VStack(alignment:.leading,spacing:6) {
                    HStack(alignment:.firstTextBaseline,spacing:9) {
                        Text("今日待办").font(.system(size:19,weight:.semibold))
                        Text(String(format:"%02d.%02d",month,day)+" "+weekday).font(.system(size:12,design:.monospaced)).foregroundStyle(theme.quiet)
                        Spacer()
                        Text(pairing).font(.system(size:14,weight:.medium,design:.monospaced)).foregroundStyle(theme.accent)
                    }
                    HStack(spacing:3) {
                        ForEach(0..<min(max(count,1),25),id:\.self) { i in
                            Capsule().fill(CGFloat(i)<(ratio*CGFloat(min(count,25))).rounded() ? theme.accent : theme.ink.opacity(0.15))
                        }
                    }.frame(height:3)
                }
            case .paper:
                VStack(alignment:.leading,spacing:3) {
                    Text("今日清单").font(.custom("Songti SC",size:24).weight(.bold))
                    Text("\(month) 月 \(day) 日   ·   \(weekday)").font(.system(size:12,design:.serif)).foregroundStyle(theme.accent)
                }
                Spacer()
                Text("\(done) / \(count)").font(.system(size:17,weight:.medium,design:.serif)).italic().foregroundStyle(theme.accent)
            }
        }
        .foregroundStyle(theme.ink).frame(height:53)
        .accessibilityElement(children:.combine)
    }
}

struct TaskLabel: View {
    let theme: Theme
    let title: String
    var starred=false
    var completed=false
    var daily=false
    var onCheck: () -> Void = {}
    var onEdit: () -> Void = {}
    var onStar: () -> Void = {}
    var body: some View {
        HStack(spacing:7) {
            Button(action:onCheck) {
                Image(systemName:completed ? "checkmark.\(theme.mark).fill" : theme.mark)
                    .font(.system(size:18, weight:.regular)).foregroundStyle(completed ? theme.accent : theme.ink.opacity(0.44))
                    .frame(width:24,height:32).contentShape(Rectangle())
            }.accessibilityLabel(completed ? "取消完成，"+title : "完成，"+title)
            Button(action:onEdit) {
                Text(title).multilineTextAlignment(.leading).font(theme.font)
                    .strikethrough(completed).foregroundStyle(completed ? theme.quiet : theme.ink)
                    .frame(maxWidth:.infinity,minHeight:32,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                    .contentShape(Rectangle())
            }.accessibilityLabel("编辑，"+title)
            if daily {
                Image(systemName:"repeat").font(.system(size:12,weight:.medium))
                    .foregroundStyle(theme.accent).accessibilityLabel("每天重复").help("每天重复")
            }
            if !completed {
                Button(action:onStar) {
                    Image(systemName:starred ? "star.fill" : "star").font(.system(size:14))
                        .foregroundStyle(starred ? theme.star : theme.ink.opacity(0.32))
                        .frame(width:24,height:32).contentShape(Rectangle())
                }.accessibilityLabel((starred ? "取消星标，" : "加星置顶，")+title)
            }
        }.buttonStyle(.plain).padding(.vertical,5).frame(minHeight:43)
    }
}

struct DividerLine: View {
    let theme: Theme
    var top=false
    var body: some View {
        Rectangle().fill(top && theme == .paper ? theme.accent.opacity(0.6) : theme.rule).frame(height:top && theme == .paper ? 1.3 : 0.7)
    }
}
