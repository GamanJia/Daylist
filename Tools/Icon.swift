import SwiftUI

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:94,style:.continuous)
                .fill(LinearGradient(colors:[.white,Color(red:0.91,green:0.94,blue:1.0)],startPoint:.top,endPoint:.bottom))
                .frame(width:416,height:416).shadow(color:.black.opacity(0.23),radius:10,y:7)
            VStack(spacing:33) {
                ForEach(0..<3) { i in
                    HStack(spacing:27) {
                        if i==0 {
                            Image(systemName:"checkmark.circle.fill").font(.system(size:70,weight:.semibold))
                                .foregroundStyle(.blue).frame(width:70,height:70)
                        } else {
                            Circle().strokeBorder(Color(red:0.51,green:0.59,blue:0.74),lineWidth:10).frame(width:61,height:61).frame(width:70,height:70)
                        }
                        Capsule().fill(i==0 ? Color.blue : Color(red:0.14,green:0.2,blue:0.31))
                            .frame(width:i==2 ? 116:169,height:20).frame(width:169,alignment:.leading)
                    }
                }
            }
        }.frame(width:512,height:512)
    }
}

@main struct AppIcon {
    @MainActor static func main() throws {
        for size in [16,32,128,256,512] {
            for factor in [1,2] {
                let renderer=ImageRenderer(content:Mark())
                renderer.scale=CGFloat(size*factor)/512
                let image=NSBitmapImageRep(cgImage:renderer.cgImage!)
                let path=".build/Daylist.iconset/icon_\(size)x\(size)"+(factor==2 ? "@2x":"")+".png"
                try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path))
            }
        }
    }
}
