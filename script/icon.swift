import AppKit
let path="Artwork.iconset"
try? FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
 for factor in [1,2]{
 let n=size*factor
 let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:image)
 NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
 let bg=NSBezierPath(roundedRect:NSRect(x:65,y:65,width:894,height:894),xRadius:205,yRadius:205)
 NSGradient(starting:NSColor(calibratedRed:0.065,green:0.06,blue:0.14,alpha:1),ending:NSColor(calibratedRed:0.19,green:0.15,blue:0.32,alpha:1))!.draw(in:bg,angle:80)
 let bars=[(0,115),(65,295),(120,445),(163,610),(100,450),(38,295),(-20,218),(-67,195),(-117,166),(-55,238),(36,330),(112,425),(175,493),(82,248),(33,122)]
 for (i,p) in bars.enumerated(){
 let col=NSColor(calibratedHue:0.51+CGFloat(i)*0.018,saturation:0.59,brightness:1,alpha:1)
 col.setFill()
 NSBezierPath(roundedRect:NSRect(x:CGFloat(181+i*45),y:CGFloat(464+p.0-p.1/2),width:31,height:CGFloat(p.1)),xRadius:16,yRadius:16).fill()
 }
 try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path+"/icon_\(size)x\(size)"+(factor==2 ? "@2x":"")+".png"))
 }
}
