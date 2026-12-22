import Foundation
import PDFKit
let pdf = PDFDocument(url:URL(fileURLWithPath:CommandLine.arguments[1]))!
let text = pdf.string ?? ""
for phrase in ["南岸咖啡","吧台冷藏柜","后厨冷冻柜","调整设备","-16.2","-8.0","3.6","合规证明"] {
  precondition(text.contains(phrase),"Missing "+phrase)
}
print("PDF pages",pdf.pageCount)
print(text)
let page=pdf.page(at:0)!
let image=page.thumbnail(of:NSSize(width:595,height:842),for:.mediaBox)
let data=NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
try data.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
