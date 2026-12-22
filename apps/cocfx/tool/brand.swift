// CoCFX original artwork. Run with swift tool/brand.swift from the project root.
import AppKit
let catalog = "ios/Runner/Assets.xcassets/"
func render(size: Int, path: String, launch: Bool = false) throws {
  let n = CGFloat(size)
  let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = CGContext(data: nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:rgb,bitmapInfo: launch ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
  ctx.scaleBy(x:n/1024,y:n/1024)
  func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat)->CGColor {CGColor(colorSpace:rgb,components:[r/255,g/255,b/255,1])!}
  let white=color(246,255,247), lime=color(201,253,123)
  if launch {ctx.addPath(CGPath(roundedRect:CGRect(x:0,y:0,width:1024,height:1024),cornerWidth:230,cornerHeight:230,transform:nil));ctx.clip()}
  let grad=CGGradient(colorsSpace:rgb,colors:[color(0,132,102),color(2,58,53)] as CFArray,locations:[0,1])!
  ctx.drawLinearGradient(grad,start:CGPoint(x:0,y:1024),end:CGPoint(x:1024,y:0),options:[])
  ctx.setStrokeColor(white);ctx.setLineWidth(108);ctx.setLineCap(.round)
  ctx.addArc(center:CGPoint(x:507,y:512),radius:332,startAngle:0.758,endAngle:2*CGFloat.pi-0.758,clockwise:false)
  ctx.strokePath()
  ctx.setStrokeColor(lime);ctx.setLineWidth(92)
  ctx.move(to:CGPoint(x:503,y:441));ctx.addLine(to:CGPoint(x:503,y:661));ctx.strokePath()
  ctx.setFillColor(lime);ctx.fillEllipse(in:CGRect(x:403,y:311,width:200,height:200))
  ctx.setStrokeColor(white);ctx.setLineWidth(38)
  for (y,w) in [(562,144),(463,90)]{
    ctx.move(to:CGPoint(x:674,y:y));ctx.addLine(to:CGPoint(x:674+w,y:y));ctx.strokePath()
  }
  let png = NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
  try png.write(to:URL(fileURLWithPath:path))
}
let dir=catalog+"AppIcon.appiconset/"
let json=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:dir+"Contents.json"))) as! [String:Any]
for item in json["images"] as! [[String:String]] {
  let n=Double(item["size"]!.split(separator:"x")[0])! * Double(item["scale"]!.dropLast())!
  try render(size:Int(n),path:dir+item["filename"]!)
}
for (i,suffix) in ["","@2x","@3x"].enumerated(){
  try render(size:80*(i+1),path:catalog+"LaunchImage.imageset/LaunchImage"+suffix+".png",launch:true)
}
try render(size:320,path:"assets/mark.png",launch:true)
