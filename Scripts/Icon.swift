import AppKit
import Foundation

let path=".build/Radio.iconset"
try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
func color(_ hex:Int)->NSColor {
    NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
}
func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat,_ colors:[Int]){
    let outline=NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
    if colors.count==1 {color(colors[0]).setFill();outline.fill()}
    else{NSGradient(colors:colors.map(color))!.draw(in:outline,angle:90)}
}
func draw(){
    box(94,88,836,836,183,[0x344d6d,0x425c7e,0x8babca])
    box(104,107,816,806,176,[0x435c7c,0x6486ad,0x95b0cd])
    box(119,126,786,771,162,[0x999fa7,0xd9dcdf,0xffffff])
    box(129,137,766,750,151,[0xa1a8b0,0xdbdfe3,0xebeef0])
    box(192,540,640,259,45,[0x596469,0x192328])
    box(209,556,606,224,31,[0xb5c691,0xdde9b8,0x90a17b])
    box(234,671,556,5,1,[0x384837])
    for i in 0...20{
        let h:CGFloat=i%5==0 ? 67:37
        box(236+CGFloat(i)*27,671-h,7,h,2,[0x354738])
    }
    box(546,584,15,177,4,[0xc23620])
    for row in 0..<8 {
        for col in 0..<10 {
            let x=209+CGFloat(col)*33,y=231+CGFloat(row)*33
            box(x,y-3,22,22,11,[0xf4f4f4])
            box(x,y,22,22,11,[0x4a5864,0x19252e])
        }
    }
    box(550,211,278,278,139,[0xfbfafa,0x777d85])
    box(554,218,270,270,135,[0x253748,0x384a5b])
    box(571,236,236,236,118,[0xa3a8ae,0xffffff])
    box(584,249,210,210,105,[0xffffff,0xb9bfc6,0xe3e5e8])
    box(680,364,18,82,8,[0x45566b])
}
for size in [16,32,128,256,512] {
    for zoom in [1,2]{
        let n=size*zoom
        guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),let ctx=NSGraphicsContext(bitmapImageRep:rep) else{fatalError()}
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=ctx
        let scale=CGFloat(n)/1024
        ctx.cgContext.scaleBy(x:scale,y:scale)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let suffix=zoom==1 ? "":"@2x"
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(path)/icon_\(size)x\(size)\(suffix).png"))
    }
}
// ICNS entries for standard and Retina PNGs.
func chunk(_ type:String,_ bytes:Data)->Data{
    var result=Data(type.utf8)
    var length=UInt32(8+bytes.count).bigEndian
    withUnsafeBytes(of:&length){result.append(contentsOf:$0)}
    result.append(bytes)
    return result
}
var payload=Data()
for (size,a,b) in [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),(256,"ic08","ic14"),(512,"ic09","ic10")] {
    for (tag,suffix) in [(a,""),(b,"@2x")]{
        let bytes=try Data(contentsOf:URL(fileURLWithPath:"\(path)/icon_\(size)x\(size)\(suffix).png"))
        payload.append(chunk(tag,bytes))
    }
}
try chunk("icns",payload).write(to:URL(fileURLWithPath:".build/Radio.icns"))
