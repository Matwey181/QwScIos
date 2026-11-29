import SwiftUI
import Combine

struct MotionPresetCatalog:Decodable {
    struct Template:Decodable,Identifiable{var id:String;var name:String;var category:String;var duration:Int;var tracks:[MotionTrack]}
    struct Curve:Decodable,Identifiable{var id:String;var name:String;var group:String;var curve:String}
    var templates:[Template];var curves:[Curve]
    static let shared:Self={
        guard let url=Bundle.main.url(forResource:"motion-presets",withExtension:"json"),let data=try? Data(contentsOf:url),let value=try? JSONDecoder().decode(Self.self,from:data)else{fatalError("Missing motion presets")};return value
    }()
}

struct MotionPanel:View {
    @ObservedObject var editor:Editor
    var close:()->Void
    var showVideo:()->Void
    @Environment(\.q) private var q
    @State private var time=0.0
    @State private var playing=false
    @State private var lastDate:Date?
    @State private var tab="tracks"
    @State private var property="x"
    @State private var target=""
    @State private var group=false
    @State private var trackID:String?
    @State private var keyTime:Int?
    @State private var autoKey=true
    @State private var dragBase=CGPoint.zero
    private let timer=Timer.publish(every:1/60,on:.main,in:.common).autoconnect()
    private var data:MotionData{editor.project.motion ?? MotionData()}
    private var selectedTrack:MotionTrack?{data.tracks.first{$0.id==trackID}}
    private var selectedKey:MotionKey?{selectedTrack?.keys.first{$0.t==keyTime}}
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:8){
                QIconButton(icon:playing ? "Stop":"Play",label:"Воспроизведение"){playing.toggle();lastDate=nil;if time>=Double(data.dur){time=0}}
                Text(String(format:"%.2f / %.2f с",time/1000,Double(data.dur)/1000)).font(qfont(14,.semibold)).monospacedDigit().lineLimit(1)
                Spacer(minLength:0)
                Button("Отменить"){playing=false;editor.undo()}.disabled(editor.undoStack.isEmpty)
                Button("Готово"){close()}.accessibilityIdentifier("motion-done")
            }.font(qfont(14,.medium)).padding(.horizontal,14)
            Slider(value:$time,in:0...Double(max(1,data.dur)),onEditingChanged:{if $0{playing=false}}).tint(q.color("primary")).padding(.horizontal,14)
            if !data.tracks.isEmpty{ScrollView(.vertical){timelineContent}.frame(maxHeight:96)}
            HStack(spacing:6){ForEach([("tracks","Свойства"),("templates","Шаблоны"),("curve","Кривая"),("more","Ещё")],id:\.0){id,title in
                Button{tab=id}label:{Text(title).font(qfont(12,.medium)).lineLimit(1).padding(.horizontal,6).frame(maxWidth:.infinity,minHeight:36).background(tab==id ? q.color("secondaryContainer"):.clear,in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(tab==id ? .clear:q.color("outline"),lineWidth:1))}.buttonStyle(QPressStyle())
            }}.padding(.horizontal,14).padding(.vertical,8)
            ScrollView{VStack(alignment:.leading,spacing:16){
                if tab=="tracks"{tracksContent}
                if tab=="templates"{templatesContent}
                if tab=="curve"{curveContent}
                if tab=="more"{settingsContent}
            }.padding(16)}
        }
        .padding(.vertical,10).qSurface(28,"surfaceContainerLow",glass:true,alpha:0.985)
        .accessibilityIdentifier("motion-bar")
        .onAppear{target=editor.selected.first?.id ?? "";editor.motionEditing=true;editor.motionTime=time;editor.motionDrag={translation,state in moveTarget(translation,state:state)}}
        .onChange(of:time){_,value in editor.motionTime=value}
        .onChange(of:editor.selection){_,_ in target=editor.selected.first?.id ?? "";trackID=nil;keyTime=nil}
        .onDisappear{playing=false;editor.motionEditing=false;editor.motionTime=0;editor.motionDrag=nil}
        .onReceive(timer){date in
            guard playing else{return}
            let delta=lastDate.map{date.timeIntervalSince($0)*1000} ?? 0;lastDate=date;time+=min(100,delta)
            if time>Double(data.dur){if data.loop{time=time.truncatingRemainder(dividingBy:Double(data.dur))}else{time=Double(data.dur);playing=false}}
        }
    }
    private var tracksContent:some View{
        VStack(alignment:.leading,spacing:14){
            if target.isEmpty{Text("Выберите объект на холсте").font(qfont(13)).foregroundStyle(q.color("onSurfaceVariant"))}
            QToggle("Автоключ при перемещении",isOn:$autoKey)
            if let n=editor.project.nodes.first(where:{$0.id==target}),!n.group.isEmpty{QToggle("Анимировать всю группу",isOn:Binding(get:{group},set:{v in group=v;if v && !MotionData.properties.prefix(7).contains(where:{$0.0==property}){property="x"}}))}
            if let node=editor.project.nodes.first(where:{$0.id==target}){
                Text(group ? "Группа":(node.name.isEmpty ? "Слой":node.name)).font(qfont(14,.semibold))
                ForEach(group ? Array(MotionData.properties.prefix(7)):Array(MotionData.properties.prefix(11)),id:\.0){id,title in
                    motionProperty(id,title: title,node:node)
                }
            }
            if let key=selectedKey,let tr=selectedTrack{
                StudioCard(title:"Ключ \(key.t) мс"){
                    QNumber(title:"Время, мс",value:Binding(get:{CGFloat(key.t)},set:{v in let t=min(data.dur,max(0,Int(v)));updateKey{ $0.t=t };keyTime=t}))
                    if tr.prop=="fill"{ColorPicker("Цвет",selection:Binding(get:{Color(argb:key.c)},set:{v in updateKey{$0.c=UIColor(v).argb}}))}
                    else if tr.prop=="shape"{LinkChoiceField(title:"Форма",selection:Binding(get:{key.s},set:{v in updateKey{$0.s=v}}),items:Catalog.shared.shapes.map{($0.id,$0.name)})}
                    else{QNumber(title:"Значение",value:Binding(get:{CGFloat(key.v)},set:{v in updateKey{$0.v=Double(v)}}))}
                    Button("Настроить кривую"){tab="curve"}
                    Button("Удалить ключ",role:.destructive){edit{m in if let i=m.tracks.firstIndex(where:{$0.id==tr.id}){m.tracks[i].keys.removeAll{$0.t==key.t}}};keyTime=nil}
                }
            }
        }
    }
    private func propertyTrack(_ id:String,node:Node)->MotionTrack?{
        let grouped=group && !node.group.isEmpty,ref=grouped ? node.group:node.id
        return data.tracks.last{$0.ref==ref && $0.group==grouped && $0.prop==id}
    }
    private func propertyRest(_ id:String,node:Node)->Double{
        ["sc":1,"sx":1,"sy":1,"op":1,"cr":Double(node.corner),"w":Double(node.w),"h":Double(node.h),"bl":Double(node.softBlur)][id] ?? 0
    }
    private func propertyRange(_ id:String)->ClosedRange<Double>{
        let edge=Double(max(editor.project.w,editor.project.h))
        switch id{
        case "x","y":return -edge*0.6...edge*0.6
        case "sc","sx","sy":return 0...3
        case "rot":return -360...360
        case "op":return 0...1
        case "cr":return 0...200
        case "bl":return 0...40
        default:return 0...edge
        }
    }
    private func motionProperty(_ id:String,title:String,node:Node)->some View{
        let tr=propertyTrack(id,node:node),value=tr?.value(time,propertyRest(id,node:node)) ?? propertyRest(id,node:node)
        let key=tr?.keys.first{abs($0.t-Int(time))<1},range=propertyRange(id)
        return VStack(spacing:0){
            HStack{
                Text(title).font(qfont(13,.medium)).foregroundStyle(q.color("onSurfaceVariant"))
                Spacer()
                Text(String(format:"%.2f",value)).font(qfont(12,.medium)).monospacedDigit()
                Button{property=id;if let tr,let key{edit{m in if let i=m.tracks.firstIndex(where:{$0.id==tr.id}){m.tracks[i].keys.removeAll{$0.t==key.t}}}}else{addKey()}}label:{Image(systemName:key==nil ? "diamond":"diamond.fill").frame(width:44,height:40)}
            }
            Slider(value:Binding(get:{min(range.upperBound,max(range.lowerBound,value))},set:{v in
                property=id
                var track=propertyTrack(id,node:node) ?? MotionTrack(group:group && !node.group.isEmpty,ref:group && !node.group.isEmpty ? node.group:node.id,prop:id)
                let t=Int(time),old=track.keys.first{$0.t==t}
                track.keys.removeAll{$0.t==t};track.keys.append(MotionKey(t:t,v:v,e:old?.e ?? MotionCurve.standard));track.keys.sort{$0.t<$1.t}
                var m=data;if let i=m.tracks.firstIndex(where:{$0.id==track.id}){m.tracks[i]=track}else{m.tracks.append(track)};editor.project.motion=m
                trackID=track.id;keyTime=t
            }),in:range,onEditingChanged:{active in playing=false;if active{editor.checkpoint()}else{editor.saveSoon()}}).tint(q.color("primary"))
        }
    }
    private var timelineContent:some View{
        VStack(spacing:4){
            ForEach(data.tracks){tr in
                VStack(alignment:.leading,spacing:8){
                    HStack{
                        Text((MotionData.properties.first{$0.0==tr.prop}?.1 ?? tr.prop)+" · "+targetName(tr)).font(qfont(14,.semibold));Spacer()
                        Button(role:.destructive){edit{$0.tracks.removeAll{$0.id==tr.id}}}label:{Image(systemName:"trash")}
                    }
                    GeometryReader{g in
                        ZStack(alignment:.leading){
                            Capsule().fill(q.color("outlineVariant")).frame(height:2)
                            Rectangle().fill(q.color("primary")).frame(width:2,height:28).offset(x:max(0,g.size.width-16)*time/Double(max(1,data.dur))+7)
                            ForEach(Array(tr.keys.enumerated()),id:\.offset){_,key in
                                Button{playing=false;trackID=tr.id;keyTime=key.t;time=Double(key.t);property=tr.prop;target=tr.group ? (editor.project.nodes.first{$0.group==tr.ref}?.id ?? target):tr.ref;group=tr.group}label:{Image(systemName:trackID==tr.id && keyTime==key.t ? "diamond.fill":"diamond").font(.system(size:16)).foregroundStyle(q.color("primary"))}
                                    .offset(x:max(0,g.size.width-16)*Double(key.t)/Double(max(1,data.dur)))
                            }
                        }.frame(height:32)
                    }.frame(height:32)
                }.padding(12).qSurface(18,trackID==tr.id ? "secondaryContainer":"surfaceContainer")
            }
        }.padding(.horizontal,14)
    }
    private var templatesContent:some View{
        VStack(alignment:.leading,spacing:14){
            Text("Шаблон добавляется к выбранному объекту с текущего времени.").font(qfont(13))
            ForEach([("enter","Появление"),("exit","Исчезновение"),("attention","Акцент"),("loop","Циклы"),("ui","Интерфейс"),("shape","Формы")],id:\.0){category,title in
                Text(title).font(qfont(18,.semibold))
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){ForEach(MotionPresetCatalog.shared.templates.filter{$0.category==category && applicable($0.id)}){preset in
                    Button{apply(preset)}label:{Text(presetTitle(preset)).font(qfont(14,.medium)).frame(maxWidth:.infinity,minHeight:48).qSurface(16,"surfaceContainerHigh")}.buttonStyle(QPressStyle()).disabled(target.isEmpty)
                }}
            }
        }
    }
    private var curveContent:some View{
        VStack(alignment:.leading,spacing:14){
            if let key=selectedKey{
                MotionCurvePreview(curve:key.e).frame(height:150).padding(16).qSurface(24,"surfaceContainer")
                Text("Кривая действует от выбранного ключа до следующего.").font(qfont(13))
                LinkChoiceField(title:"Тип кривой",selection:Binding(get:{String(key.e.split(separator:":").first ?? "lin")},set:{v in updateKey{$0.e=["lin":"lin","bz":"bz:0.2,0,0,1","sp":"sp:380,0.8","bn":"bn:3,0.5","el":"el:2.5,9","st":"st:4,1","ch":MotionCurve.emphasized][v] ?? "lin"}}),items:[("lin","Линейная"),("bz","Кубическая Безье"),("sp","Пружина"),("bn","Отскок"),("el","Эластичная"),("st","Ступени"),("ch","Material 3 Emphasized")])
                curveParameters(key.e)
                ForEach(Array(Dictionary(grouping:MotionPresetCatalog.shared.curves,by:\.group).keys.sorted()),id:\.self){group in
                    Text(group).font(qfont(16,.semibold))
                    ForEach(MotionPresetCatalog.shared.curves.filter{$0.group==group}){curve in
                        QChip(title:curve.name,selected:key.e==curve.curve){updateKey{$0.e=curve.curve}}
                    }
                }
            }else{Text("Выберите ромб ключа на вкладке «Свойства».").font(qfont(16))}
        }
    }
    @ViewBuilder private func curveParameters(_ encoded:String)->some View{
        let bits=encoded.split(separator:":",maxSplits:1),type=String(bits.first ?? "lin")
        let values=bits.count>1 ? bits[1].split(separator:",").compactMap{Double($0)}:[]
        let names=["bz":["X1","Y1","X2","Y2"],"sp":["Жёсткость","Демпфирование"],"bn":["Отскоков","Упругость"],"el":["Циклы","Затухание"],"st":["Ступеней","В конце: 1 / в начале: 0"]][type] ?? []
        ForEach(Array(names.enumerated()),id:\.offset){index,title in
            if values.indices.contains(index){QNumber(title:title,value:Binding(get:{CGFloat(values[index])},set:{v in var p=values;p[index]=Double(v);updateKey{$0.e=type+":"+p.map{String($0)}.joined(separator:",")}}))}
        }
    }
    private var settingsContent:some View{
        VStack(alignment:.leading,spacing:16){
            QNumber(title:"Длительность, мс",value:Binding(get:{CGFloat(data.dur)},set:{v in edit{$0.dur=min(3_600_000,max(100,Int(v)))};time=min(time,Double(data.dur))}))
            QToggle("Повторять",isOn:Binding(get:{data.loop},set:{v in edit{$0.loop=v}}))
            if editor.project.pages.count>1{
                Text("Переход по времени").font(qfont(18,.semibold))
                ForEach(editor.project.pages){page in Button("В \(String(format:"%.2f",time/1000)) с → \(page.name)"){addJump(page.id)}}.font(qfont(14))
                ForEach(Array(data.jumps.enumerated()),id:\.offset){index,jump in HStack{Text("\(jump.t) мс → \(editor.project.pages.first{$0.id==jump.to}?.name ?? jump.to)");Spacer();Button(role:.destructive){edit{$0.jumps.remove(at:index)}}label:{Image(systemName:"trash")}}}
            }
            LinkPill(title:"Экспорт MP4 / последовательности PNG",icon:"film"){playing=false;showVideo()}
            Button("Удалить всю анимацию",role:.destructive){editor.edit{$0.motion=nil};time=0;playing=false}
        }
    }
    private func edit(_ change:(inout MotionData)->Void){editor.edit{p in var m=p.motion ?? MotionData();change(&m);p.motion=m}}
    private func addJump(_ destination:String){let source=editor.project.pages[editor.project.active].id,jump=MotionJump(t:Int(time),from:source,to:destination);edit{$0.jumps.append(jump)}}
    private func targetName(_ tr:MotionTrack)->String{tr.group ? "Группа":editor.project.nodes.first{$0.id==tr.ref}?.name ?? "Слой"}
    private func moveTarget(_ translation:CGPoint,state:UIGestureRecognizer.State){
        guard !target.isEmpty,!playing else{return}
        let ref=target,t=Int(time)
        if state == .began{
            editor.checkpoint()
            if autoKey{dragBase=CGPoint(x:data.tracks.last{$0.ref==ref && $0.prop=="x" && !$0.group}?.value(time,0) ?? 0,y:data.tracks.last{$0.ref==ref && $0.prop=="y" && !$0.group}?.value(time,0) ?? 0)}
            else if let n=editor.project.nodes.first(where:{$0.id==ref}){dragBase=CGPoint(x:n.x,y:n.y)}
        }
        if autoKey{
            var m=data
            for (prop,value) in [("x",Double(dragBase.x+translation.x)),("y",Double(dragBase.y+translation.y))]{
                if let i=m.tracks.firstIndex(where:{$0.ref==ref && $0.prop==prop && !$0.group}){m.tracks[i].keys.removeAll{$0.t==t};m.tracks[i].keys.append(MotionKey(t:t,v:value,e:MotionCurve.standard));m.tracks[i].keys.sort{$0.t<$1.t}}
                else{var tr=MotionTrack(ref:ref,prop:prop);if t>0{tr.keys.append(MotionKey(t:0,v:0,e:MotionCurve.standard))};tr.keys.append(MotionKey(t:t,v:value,e:MotionCurve.standard));m.tracks.append(tr)}
            }
            editor.project.motion=m
        }else if let i=editor.project.nodes.firstIndex(where:{$0.id==ref}){editor.project.nodes[i].x=dragBase.x+translation.x;editor.project.nodes[i].y=dragBase.y+translation.y}
        if state == .ended || state == .cancelled{editor.saveSoon()}
    }
    private func updateKey(_ change:(inout MotionKey)->Void){guard let id=trackID,let t=keyTime else{return};edit{m in guard let i=m.tracks.firstIndex(where:{$0.id==id}),let j=m.tracks[i].keys.firstIndex(where:{$0.t==t})else{return};change(&m.tracks[i].keys[j]);m.tracks[i].keys.sort{$0.t<$1.t}}}
    private func addKey(){
        guard let node=editor.project.nodes.first(where:{$0.id==target})else{return}
        let isGroup=group && !node.group.isEmpty,ref=isGroup ? node.group:node.id,t=Int(time.rounded())
        var track=data.tracks.first{$0.ref==ref && $0.group==isGroup && $0.prop==property} ?? MotionTrack(ref:ref,prop:property)
        track.group=isGroup
        let rest:[String:Double]=["sc":1,"sx":1,"sy":1,"op":1,"cr":Double(node.corner),"w":Double(node.w),"h":Double(node.h),"bl":Double(node.softBlur)]
        let key=MotionKey(t:t,v:track.value(time,rest[property] ?? 0),c:node.fill,s:node.shapeId,e:MotionCurve.standard)
        track.keys.removeAll{$0.t==t};track.keys.append(key);track.keys.sort{$0.t<$1.t}
        edit{m in if let i=m.tracks.firstIndex(where:{$0.id==track.id}){m.tracks[i]=track}else{m.tracks.append(track)}}
        trackID=track.id;keyTime=t
    }
    private func previousKey(){playing=false;time=Double(data.tracks.flatMap(\.keys).map(\.t).filter{Double($0)<time-0.5}.max() ?? 0)}
    private func nextKey(){playing=false;time=Double(data.tracks.flatMap(\.keys).map(\.t).filter{Double($0)>time+0.5}.min() ?? data.dur)}
    private func applicable(_ id:String)->Bool{let kind=editor.project.nodes.first{$0.id==target}?.kind;if id=="morph"{return !group && kind=="SHAPE"};if ["press","corner-pop"].contains(id){return !group && kind=="RECT"};return true}
    private func presetTitle(_ p:MotionPresetCatalog.Template)->String{let key="tpl_"+p.id;let value=tr(key);return value==key ? p.name:value}
    private func apply(_ preset:MotionPresetCatalog.Template){
        guard let node=editor.project.nodes.first(where:{$0.id==target})else{return}
        if preset.id=="morph" && node.kind != "SHAPE"{return}
        if ["corner-pop","press"].contains(preset.id) && node.kind != "RECT"{return}
        let start=Int(time),isGroup=group && !node.group.isEmpty
        let tracks=preset.tracks.filter{!(preset.id=="press" && node.corner<=0 && $0.prop=="cr")}.map{original in var tr=original;tr.id=UUID().uuidString;tr.ref=isGroup ? node.group:node.id;tr.group=isGroup;tr.keys=tr.keys.map{key in var k=key;k.t+=start;if tr.prop=="cr"{k.v=preset.id=="corner-pop" && key.t>0 && key.t<preset.duration ? max(2.2*Double(node.corner),24):k.v/16*Double(node.corner)};if tr.prop=="shape",k.s=="circle"{k.s=node.shapeId};return k};return tr}
        edit{m in m.tracks+=tracks;m.dur=max(m.dur,start+preset.duration)}
        trackID=tracks.first?.id;keyTime=tracks.first?.keys.first?.t;playing=true;lastDate=nil
    }
}

struct MotionCurvePreview:View {
    var curve:String
    @Environment(\.q) private var q
    var body:some View{Canvas{context,size in
        let rect=CGRect(x:10,y:20,width:max(1,size.width-20),height:max(1,size.height-40))
        var grid=Path();for i in 0...4{let f=CGFloat(i)/4;grid.move(to:CGPoint(x:rect.minX+rect.width*f,y:rect.minY));grid.addLine(to:CGPoint(x:rect.minX+rect.width*f,y:rect.maxY));grid.move(to:CGPoint(x:rect.minX,y:rect.minY+rect.height*f));grid.addLine(to:CGPoint(x:rect.maxX,y:rect.minY+rect.height*f))};context.stroke(grid,with:.color(q.color("outlineVariant")),style:StrokeStyle(lineWidth:1,dash:[4,6]))
        var path=Path();for i in 0...240{let t=Double(i)/240,value=MotionCurve.at(curve,t),p=CGPoint(x:rect.minX+rect.width*t,y:rect.maxY-rect.height*value);if i==0{path.move(to:p)}else{path.addLine(to:p)}};context.stroke(path,with:.color(q.color("primary")),style:StrokeStyle(lineWidth:4,lineCap:.round,lineJoin:.round))
    }}
}
struct MotionPreview:UIViewRepresentable {
    var project:Project;var renderer:DocumentRenderer
    var onDrag:((CGPoint,UIGestureRecognizer.State)->Void)?=nil
    func makeUIView(context:Context)->MotionPreviewView{MotionPreviewView(frame:.zero)}
    func updateUIView(_ view:MotionPreviewView,context:Context){view.project=project;view.renderer=renderer;view.onDrag=onDrag;view.setNeedsDisplay()}
}
final class MotionPreviewView:UIView {
    var project=Project();var renderer:DocumentRenderer?
    var onDrag:((CGPoint,UIGestureRecognizer.State)->Void)?
    override init(frame:CGRect){super.init(frame:frame);isOpaque=false;addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(drag(_:))))}
    required init?(coder:NSCoder){fatalError()}
    @objc private func drag(_ gesture:UIPanGestureRecognizer){let s=max(0.001,min(bounds.width/project.w,bounds.height/project.h)),p=gesture.translation(in:self);onDrag?(CGPoint(x:p.x/s,y:p.y/s),gesture.state)}
    override func draw(_ rect:CGRect){guard let c=UIGraphicsGetCurrentContext(),let renderer else{return};let s=min(bounds.width/project.w,bounds.height/project.h);c.saveGState();c.translateBy(x:(bounds.width-project.w*s)/2,y:(bounds.height-project.h*s)/2);c.scaleBy(x:s,y:s);renderer.draw(project,in:c);c.restoreGState()}
}
