import SwiftUI
import AVFoundation
import ZIPFoundation

@MainActor final class CanvasVideoWriter {
    let url:URL
    let size:CGSize
    private let writer:AVAssetWriter
    private let input:AVAssetWriterInput
    private let adaptor:AVAssetWriterInputPixelBufferAdaptor
    private var cancelled=false
    var ready:Bool{input.isReadyForMoreMediaData && writer.status == .writing}
    init(project:Project,longEdge:Int,fps:Int)throws{
        let scale=CGFloat(longEdge)/max(project.w,project.h)
        size=CGSize(width:max(2,(Int(project.w*scale)/2)*2),height:max(2,(Int(project.h*scale)/2)*2))
        url=FileManager.default.temporaryDirectory.appendingPathComponent("Qwel-\(UUID().uuidString).mp4")
        writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let settings:[String:Any]=[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:Int(size.width*size.height)*fps/6,AVVideoExpectedSourceFrameRateKey:fps,AVVideoMaxKeyFrameIntervalKey:fps*2]]
        input=AVAssetWriterInput(mediaType:.video,outputSettings:settings)
        input.expectsMediaDataInRealTime=false
        adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:Int(size.width),kCVPixelBufferHeightKey as String:Int(size.height),kCVPixelBufferCGImageCompatibilityKey as String:true,kCVPixelBufferCGBitmapContextCompatibilityKey as String:true])
        guard writer.canAdd(input)else{throw CocoaError(.featureUnsupported)}
        writer.add(input)
        guard writer.startWriting()else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
        writer.startSession(atSourceTime:.zero)
    }
    func append(_ project:Project,renderer:DocumentRenderer,time:CMTime,touch:CGPoint?=nil)throws{
        guard !cancelled,ready else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
        var buffer:CVPixelBuffer?
        guard let pool=adaptor.pixelBufferPool,CVPixelBufferPoolCreatePixelBuffer(nil,pool,&buffer)==kCVReturnSuccess,let buffer else{throw CocoaError(.fileWriteOutOfSpace)}
        CVPixelBufferLockBaseAddress(buffer,[]);defer{CVPixelBufferUnlockBaseAddress(buffer,[])}
        guard let context=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)else{throw CocoaError(.fileWriteUnknown)}
        context.setFillColor(UIColor.black.cgColor);context.fill(CGRect(origin:.zero,size:size))
        context.translateBy(x:0,y:size.height);context.scaleBy(x:size.width/project.w,y:-size.height/project.h)
        UIGraphicsPushContext(context);defer{UIGraphicsPopContext()}
        renderer.draw(project,in:context)
        if let touch{context.setFillColor(UIColor.white.withAlphaComponent(0.22).cgColor);context.setStrokeColor(UIColor.white.withAlphaComponent(0.8).cgColor);context.setLineWidth(1.5);context.addEllipse(in:CGRect(x:touch.x-12,y:touch.y-12,width:24,height:24));context.drawPath(using:.fillStroke)}
        guard adaptor.append(buffer,withPresentationTime:time)else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
    }
    func finish()async throws->URL{
        input.markAsFinished();await writer.finishWriting()
        guard writer.status == .completed else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
        return url
    }
    func waitUntilReady()async throws{
        while !ready{
            try Task.checkCancellation()
            if writer.status == .failed || writer.status == .cancelled{throw writer.error ?? CocoaError(.fileWriteUnknown)}
            try await Task.sleep(for:.milliseconds(2))
        }
    }
    func cancel(){cancelled=true;writer.cancelWriting();try? FileManager.default.removeItem(at:url)}
}

@MainActor enum PageVideoFrames {
    private static func mix(_ a:CGFloat,_ b:CGFloat,_ p:CGFloat)->CGFloat{a+(b-a)*p}
    private static func color(_ a:Int64,_ b:Int64,_ p:CGFloat)->Int64 {
        let from=UInt32(truncatingIfNeeded:a),to=UInt32(truncatingIfNeeded:b),t=Double(min(1,max(0,p)))
        var result:UInt32=0
        for shift in [0,8,16,24]{
            let x=Double((from>>shift)&255),y=Double((to>>shift)&255)
            let channel=UInt32(min(255,max(0,(x+(y-x)*t).rounded())))
            result |= channel<<shift
        }
        return Int64(Int32(bitPattern:result))
    }
    static func frame(_ project:Project,time:Double,allPages:Bool)->Project{
        let duration=Double(project.motion?.dur ?? 3000)
        guard allPages,project.pages.count>1 else{return MotionEvaluator.frame(project,time:time)}
        let index=min(project.pages.count-1,max(0,Int(time/duration))),local=time-Double(index)*duration
        var current=project;current.nodes=project.pages[index].nodes
        if index==project.active{current.nodes=project.nodes}
        let result=MotionEvaluator.frame(current,time:local)
        guard index>0,local<min(700,duration*0.25)else{return result}
        var previous=project;previous.nodes=project.pages[index-1].nodes
        if index-1==project.active{previous.nodes=project.nodes}
        previous=MotionEvaluator.frame(previous,time:duration)
        let p=CGFloat(MotionCurve.at(MotionCurve.emphasized,local/min(700,duration*0.25)))
        var out=result
        out.bg=color(previous.bg,result.bg,p)
        let old=Dictionary(previous.nodes.map{($0.id,$0)},uniquingKeysWith:{_,b in b})
        let nextIDs=Set(result.nodes.map(\.id))
        out.nodes=previous.nodes.filter{!nextIDs.contains($0.id)}.map{n in var n=n;n.opacity*=1-p;return n}
        out.nodes+=result.nodes.flatMap{node -> [Node] in
            var n=node
            guard let a=old[n.id]else{n.opacity*=p;return[n]}
            n.x=mix(a.x,node.x,p);n.y=mix(a.y,node.y,p)
            n.w=mix(a.w,node.w,p);n.h=mix(a.h,node.h,p)
            n.rotation=mix(a.rotation,node.rotation,p);n.opacity=mix(a.opacity,node.opacity,p)
            n.corner=mix(a.corner,node.corner,p);n.fontSize=mix(a.fontSize,node.fontSize,p)
            n.strokeWidth=mix(a.strokeWidth,node.strokeWidth,p)
            n.blur=mix(a.blur,node.blur,p);n.softBlur=mix(a.softBlur,node.softBlur,p)
            n.liquid=mix(a.liquid,node.liquid,p)
            n.liquidDepth=mix(a.liquidDepth,node.liquidDepth,p);n.liquidPower=mix(a.liquidPower,node.liquidPower,p)
            n.liquidHighlight=mix(a.liquidHighlight,node.liquidHighlight,p)
            n.liquidHighlightWidth=mix(a.liquidHighlightWidth,node.liquidHighlightWidth,p)
            n.shadowBlur=mix(a.shadowBlur,node.shadowBlur,p)
            n.shadowDx=mix(a.shadowDx,node.shadowDx,p);n.shadowDy=mix(a.shadowDy,node.shadowDy,p)
            n.gradAngle=mix(a.gradAngle,node.gradAngle,p)
            n.fill=color(a.fill,node.fill,p);n.fill2=color(a.fill2,node.fill2,p)
            n.stroke=color(a.stroke,node.stroke,p);n.shadowColor=color(a.shadowColor,node.shadowColor,p)
            n.fillOpacity=mix(a.fillOpacity,node.fillOpacity,p)
            if a.cornerRadii != nil || node.cornerRadii != nil{
                func radius(_ n:Node,_ index:Int)->CGFloat{guard let c=n.cornerRadii,c.indices.contains(index),c[index]>=0 else{return n.corner};return c[index]}
                n.cornerRadii=(0..<4).map{mix(radius(a,$0),radius(node,$0),p)}
            }
            if n.kind=="IMAGE"{
                let before=a.extras ?? LayerExtras()
                var extras=n.extras ?? LayerExtras()
                extras.cropX=mix(before.cropX,extras.cropX,p);extras.cropY=mix(before.cropY,extras.cropY,p)
                extras.imageZoom=mix(before.imageZoom,extras.imageZoom,p);n.extras=extras
            }
            if a.kind=="SHAPE",node.kind=="SHAPE",a.shapeId != node.shapeId,
               let morph=LinkMorph(from:a.shapeId,to:node.shapeId,size:CGSize(width:n.w,height:n.h)){
                n.kind="PATH";n.path=morph.svg(Double(p));n.shapeId=""
            }else if a.kind=="PATH",node.kind=="PATH",a.path != node.path{
                let morph=LinkMorph(fromPath:VectorPath.parse(a.path),toPath:VectorPath.parse(node.path))
                n.path=morph.svg(Double(p))
            }
            let changedImage=node.kind=="IMAGE" && (a.asset != node.asset || a.extras?.imageMode != node.extras?.imageMode)
            let changedText=node.kind=="TEXT" && (a.text != node.text || a.font != node.font || a.weight != node.weight)
            if !node.mask && (a.kind != node.kind || a.gradKind != node.gradKind || changedImage || changedText){
                var ghost=a;ghost.id += "-page-crossfade"
                ghost.x=n.x;ghost.y=n.y;ghost.w=n.w;ghost.h=n.h;ghost.rotation=n.rotation;ghost.fontSize=n.fontSize
                ghost.opacity=n.opacity*(1-p);n.opacity*=p
                return[ghost,n]
            }
            return[n]
        }
        return out
    }
}

struct MotionVideoPanel:View {
    @ObservedObject var editor:Editor
    var close:()->Void
    @Environment(\.q) private var q
    @State private var edge="1080"
    @State private var fps="60"
    @State private var allPages=false
    @State private var format="mp4"
    @State private var progress:Double?
    @State private var shared:SharedFile?
    @State private var task:Task<Void,Never>?
    @State private var error:String?
    var body:some View{
        VStack(alignment:.leading,spacing:16){
        ScrollView{VStack(alignment:.leading,spacing:16){
            Text("Видео проекта").font(qfont(24,.semibold))
            LinkChoiceField(title:"Формат",selection:$format,items:[("mp4","MP4 · H.264"),("png","Последовательность PNG")])
            LinkChoiceField(title:"Длинная сторона",selection:$edge,items:[("720","720 px"),("1080","1080 px"),("1440","1440 px"),("2160","2160 px")])
            LinkChoiceField(title:"Частота кадров",selection:$fps,items:[("24","24 FPS"),("30","30 FPS"),("60","60 FPS")])
            if editor.project.pages.count>1{QToggle("Все экраны с плавными переходами",isOn:$allPages)}
            Text("Сохраняются ключевые анимации, текст, размытие и стекло. После экспорта файл можно сохранить через «Поделиться».").font(qfont(14))
            if let progress{ProgressView(value:progress);Text("\(Int(progress*100))%").monospacedDigit();Button("Отменить"){task?.cancel()}}
            else{LinkPill(title:"Экспортировать",icon:"film",prominent:true){export()}}
        }}.frame(maxHeight:UIScreen.main.bounds.height*0.65)
        HStack{Spacer();Button("Готово",action:close).font(qfont(14,.semibold)).disabled(progress != nil)}
        }.padding(24).qSurface(28,"surfaceContainerHigh")
        .sheet(item:$shared){ShareSheet(urls:[$0.url])}
        .interactiveDismissDisabled(progress != nil)
        .onDisappear{task?.cancel()}
        .alert("Ошибка экспорта",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("OK"){error=nil}}message:{Text(error ?? "")}
    }
    private func export(){
        progress=0
        let project=editor.project,framesPerSecond=Int(fps) ?? 60,longEdge=Int(edge) ?? 1080,all=allPages,png=format=="png"
        task=Task{@MainActor in
            var writer:CanvasVideoWriter?
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer{try? FileManager.default.removeItem(at:folder);progress=nil}
            do{
                let duration=Double(project.motion?.dur ?? 3000)/1000*Double(all ? max(1,project.pages.count):1)
                let count=max(1,Int(ceil(duration*Double(framesPerSecond))))
                let render=DocumentRenderer(root:editor.store.root)
                if png{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}else{writer=try CanvasVideoWriter(project:project,longEdge:longEdge,fps:framesPerSecond)}
                for index in 0..<count{
                    try Task.checkCancellation()
                    let ms=Double(index)*1000/Double(framesPerSecond)
                    let frame=PageVideoFrames.frame(project,time:ms,allPages:all)
                    if png{
                        guard let bytes=render.png(frame,scale:CGFloat(longEdge)/max(project.w,project.h))else{throw CocoaError(.fileWriteUnknown)}
                        try bytes.write(to:folder.appendingPathComponent(String(format:"frame-%06d.png",index)))
                    }else if let writer{try await writer.waitUntilReady();try writer.append(frame,renderer:render,time:CMTime(value:Int64(index),timescale:Int32(framesPerSecond)))}
                    progress=Double(index+1)/Double(count)
                    if index%3==0{await Task.yield()}
                }
                if let writer{shared=SharedFile(url:try await writer.finish())}
                else{let zip=FileManager.default.temporaryDirectory.appendingPathComponent("Qwel-frames-\(UUID().uuidString).zip");try FileManager.default.zipItem(at:folder,to:zip);shared=SharedFile(url:zip)}
            }catch{writer?.cancel();if !(error is CancellationError){self.error=error.localizedDescription}}
        }
    }
}

@MainActor final class CanvasRecorder:NSObject,ObservableObject {
    @Published private(set) var recording=false
    private var writer:CanvasVideoWriter?
    private var link:CADisplayLink?
    private var started=0.0
    private weak var editor:Editor?
    private var touched:(CGPoint,Double)?
    func touch(_ point:CGPoint){touched=(point,CACurrentMediaTime())}
    func start(_ editor:Editor,longEdge:Int=1080)throws{
        guard !recording else{return}
        self.editor=editor;writer=try CanvasVideoWriter(project:editor.project,longEdge:longEdge,fps:60);started=CACurrentMediaTime();recording=true
        let link=CADisplayLink(target:self,selector:#selector(frame));link.preferredFramesPerSecond=60;link.add(to:.main,forMode:.common);self.link=link
    }
    @objc private func frame(){
        guard let editor,let writer,writer.ready else{return}
        let now=CACurrentMediaTime()
        do{try writer.append(editor.originalPlay.display ?? editor.project,renderer:editor.renderer,time:CMTime(seconds:now-started,preferredTimescale:60000),touch:touched.flatMap{now-$0.1<0.35 ? $0.0:nil})}
        catch{cancel();editor.error=error.localizedDescription}
    }
    func finish()async throws->URL{
        link?.invalidate();link=nil;recording=false
        guard let writer else{throw CocoaError(.fileWriteUnknown)}
        self.writer=nil;return try await writer.finish()
    }
    func cancel(){link?.invalidate();link=nil;writer?.cancel();writer=nil;recording=false}
}
