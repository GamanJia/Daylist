import SwiftUI
struct Sample: View {
    let t: Theme
    let date: Date
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:15) {
                DayHeading(theme:t,date:date,done:2,count:5)
                Image(systemName:"scope").font(.system(size:16)).foregroundStyle(t.quiet)
                Image(systemName:"ellipsis").font(.system(size:15,weight:.semibold)).foregroundStyle(t.quiet)
            }.padding(.vertical,14)
            DividerLine(theme:t,top:true)
            TaskLabel(theme:t,title:"修改论文摘要",starred:true)
            DividerLine(theme:t).padding(.leading,t == .paper ? 0 : 31)
            TaskLabel(theme:t,title:"整理对照实验结果")
            DividerLine(theme:t).padding(.leading,t == .paper ? 0 : 31)
            TaskLabel(theme:t,title:"晚上散步 30 分钟")
            HStack(spacing:7) {
                Image(systemName:"plus").frame(width:24).font(.system(size:16)).foregroundStyle(t.accent)
                Text("添加待办").font(.system(size:14)).foregroundStyle(t.quiet)
                Spacer()
            }.frame(height:43)
            DividerLine(theme:t)
            HStack(spacing:7) {
                Image(systemName:"chevron.right").font(.system(size:10,weight:.medium)).frame(width:20)
                Text("已完成 2 项").font(.system(size:12))
                Spacer()
            }.frame(height:43).foregroundStyle(t.quiet)
        }.padding(.horizontal,18).frame(width:334)
            .background(t.base,in:t.shape).overlay(t.shape.strokeBorder(t.border,lineWidth:1))
            .shadow(color:.black.opacity(0.15),radius:11,y:6)
    }
}
@main struct Sheet {
    @MainActor static func main() throws {
        let today=Date()
        let sample=VStack(spacing:26) {
            ForEach(0..<2,id:\.self) { row in
                HStack(spacing:28) {
                    ForEach(0..<2,id:\.self) { col in
                        let idx=row*2+col
                        let t=Theme.allCases[idx]
                        VStack(spacing:12) {
                            Sample(t:t,date:today)
                            Text(["A","B","C","D"][idx]+"   "+t.rawValue).font(.system(size:15,weight:.semibold)).foregroundStyle(Color(hex:0x233142))
                        }
                    }
                }
            }
        }.padding(30).background {
            ZStack {
                LinearGradient(colors:[Color(hex:0xE4E9F2),Color(hex:0xB7CEE8),Color(hex:0xE1E5E3)],startPoint:.topLeading,endPoint:.bottomTrailing)
                Ellipse().fill(Color(hex:0x8FAACF)).frame(width:460,height:340).blur(radius:40).offset(x:260,y: -365)
                Ellipse().fill(Color(hex:0xF5DFD0).opacity(0.92)).frame(width:520,height:170).rotationEffect(.degrees(-32)).blur(radius:35).offset(x:205,y: -160)
            }
        }.clipped()
        let renderer=ImageRenderer(content:sample)
        renderer.scale=2
        guard let image=renderer.cgImage else { fatalError("Could not render preview") }
        let data=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
        try data.write(to:URL(fileURLWithPath:"Themes.png"))
    }
}
