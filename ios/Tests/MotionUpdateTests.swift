import XCTest
import UIKit
import AVFoundation
@testable import QwelIos

final class MotionUpdateTests:XCTestCase {
    @MainActor func testPageTransitionsBlendMaterialsAndCrossfadeAssets()throws{
        var p=Project(),a=Node();a.id="layer";a.fill=0xffff0000;a.blur=20;a.liquid=0.2;a.fillOpacity=0.3
        var b=a;b.fill=0xff0000ff;b.blur=0;b.liquid=0.8;b.fillOpacity=0.9;b.cornerRadii=[4,8,12,16]
        p.nodes=[a];p.pages=[Page(id:"one",name:"One",nodes:[a]),Page(id:"two",name:"Two",nodes:[b])]
        let n=try XCTUnwrap(PageVideoFrames.frame(p,time:3350,allPages:true).nodes.first)
        XCTAssertGreaterThan(n.blur,0);XCTAssertLessThan(n.blur,20)
        XCTAssertGreaterThan(n.liquid,0.2);XCTAssertLessThan(n.liquid,0.8)
        XCTAssertGreaterThan(n.fillOpacity,0.3);XCTAssertLessThan(n.fillOpacity,0.9)
        XCTAssertNotEqual(UInt32(truncatingIfNeeded:n.fill),UInt32(truncatingIfNeeded:a.fill))
        XCTAssertNotEqual(UInt32(truncatingIfNeeded:n.fill),UInt32(truncatingIfNeeded:b.fill))
        XCTAssertEqual(n.cornerRadii?.count,4)
        a.kind="IMAGE";a.asset="before.png";b.kind="IMAGE";b.asset="after.png"
        p.nodes=[a];p.pages[0].nodes=[a];p.pages[1].nodes=[b]
        let images=PageVideoFrames.frame(p,time:3350,allPages:true).nodes
        XCTAssertEqual(images.count,2);XCTAssertEqual(Set(images.map(\.asset)),Set(["before.png","after.png"]))
        XCTAssertTrue(images.allSatisfy{$0.opacity>0 && $0.opacity<1})
    }
    @MainActor func testStandaloneMotionSource()throws{
        var p=Project();var n=Node();n.kind="SHAPE";n.shapeId="circle";p.nodes=[n]
        var motion=MotionData(),track=MotionTrack(ref:n.id,prop:"shape")
        track.keys=[MotionKey(t:0,s:"circle",e:"sp:380,0.8"),MotionKey(t:1000,s:"star-8")];motion.tracks=[track];p.motion=motion
        let code=SwiftExport.make(p,root:FileManager.default.temporaryDirectory)
        XCTAssertTrue(code.contains("QwelKeyframePlayer"));XCTAssertTrue(code.contains("enum MotionCurve"));XCTAssertTrue(code.contains("graph.setTimeline"))
        try code.write(to:FileManager.default.temporaryDirectory.appendingPathComponent("QwelMotionValidation.swift"),atomically:true,encoding:.utf8)
    }
    func testRecoveredCatalogAndCurveEndpoints()throws{
        let catalog=MotionPresetCatalog.shared
        XCTAssertEqual(catalog.templates.count,63);XCTAssertEqual(catalog.curves.count,45)
        for curve in catalog.curves{
            XCTAssertEqual(MotionCurve.at(curve.curve,0),0);XCTAssertEqual(MotionCurve.at(curve.curve,1),1)
            for i in 0...100{XCTAssertTrue(MotionCurve.at(curve.curve,Double(i)/100).isFinite)}
        }
        XCTAssertGreaterThan(MotionCurve.at("sp:300,0.35",0.2),1)
        XCTAssertEqual(MotionCurve.at("st:4,1",0.49),0.25)
        XCTAssertEqual(MotionCurve.at("st:4,0",0),0.25)
        XCTAssertTrue(MotionCurve.at("bn:1e100,0.5",0.5).isFinite)
    }
    @MainActor func testAndroidMotionFormatAndRelativeTransforms()throws{
        let json=Data(#"{"tracks":[{"id":"t","group":false,"ref":"n","prop":"x","keys":[{"t":0,"v":0,"e":"lin"},{"t":1000,"v":100,"e":"lin"}]}],"dur":1000,"loop":false}"#.utf8)
        let motion=try JSONDecoder().decode(MotionData.self,from:json)
        var p=Project(),n=Node();n.id="n";n.x=10;n.y=20;n.w=80;n.h=40;p.nodes=[n];p.motion=motion
        let at500=MotionEvaluator.frame(p,time:500)
        XCTAssertEqual(at500.nodes[0].x,60,accuracy:0.001);XCTAssertEqual(p.nodes[0].x,10)
        XCTAssertEqual(try JSONDecoder().decode(MotionData.self,from:JSONEncoder().encode(motion)),motion)
        var group=MotionTrack(group:true,ref:"g",prop:"sc");group.keys=[MotionKey(t:0,v:2)]
        p.nodes[0].group="g";p.motion?.tracks.append(group)
        XCTAssertEqual(MotionEvaluator.frame(p,time:0).nodes[0].w,160,accuracy:0.001)
    }
    @MainActor func testNewFieldsSurviveSharedEngineAndProjectArchive()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ProjectStore(root:root)
        var p=Project(),n=Node();n.cornerRadii=[0,8,16,24];n.liquidDepth=1.7;n.liquidPower=2.3;n.liquidHighlight=0.2;n.liquidHighlightWidth=2;n.appear=7;n.outer="parent";p.nodes=[n];p.motion=MotionData()
        _=try OriginalCore.shared.request(["op":"set"],project:p)
        let output=try OriginalCore.shared.project("apply",values:["shown":[:]])
        XCTAssertEqual(output.nodes[0].cornerRadii,n.cornerRadii);XCTAssertEqual(output.nodes[0].liquidPower,n.liquidPower);XCTAssertEqual(output.nodes[0].appear,7);XCTAssertEqual(output.motion,p.motion)
        try store.save(output);store.reload();XCTAssertEqual(store.projects.first?.nodes.first?.outer,"parent")
        XCTAssertEqual(Set(AppleCatalog.bundle.templates.map(\.id)).intersection(["ios-settings","ios-controls","ios-dialog","ios-home","ios-sheet"]).count,5)
        for id in ["ios26-alert","ios26-menu"]{let item=try XCTUnwrap(Catalog.shared.components.first{$0.id==id});XCTAssertFalse(AppleCatalog.variant(item,dark:false).project.nodes.isEmpty)}
    }
    @MainActor func testVideoProducesDecodableMP4()async throws{
        var p=Project();p.w=64;p.h=64;var n=Node();n.w=32;n.h=32;n.fill=0xffff0000;p.nodes=[n]
        let writer=try CanvasVideoWriter(project:p,longEdge:64,fps:30),renderer=DocumentRenderer(root:FileManager.default.temporaryDirectory)
        for i in 0..<6{try await writer.waitUntilReady();try writer.append(p,renderer:renderer,time:CMTime(value:Int64(i),timescale:30))}
        let url=try await writer.finish();defer{try? FileManager.default.removeItem(at:url)}
        let asset=AVURLAsset(url:url);let tracks=try await asset.loadTracks(withMediaType:.video)
        let duration=try await asset.load(.duration)
        XCTAssertEqual(tracks.count,1);XCTAssertGreaterThan(duration.seconds,0)
        let image=try await AVAssetImageGenerator(asset:asset).image(at:.zero)
        XCTAssertEqual(image.image.width,64);XCTAssertEqual(image.image.height,64)
    }
}
