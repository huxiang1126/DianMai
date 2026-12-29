import AppKit
import Metal
import QuartzCore

// Same analytic strokes in the transparent HUD and the offscreen renderer.
final class InkEngine {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let pipeline: MTLRenderPipelineState
  static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Dot { float4 rect,ink,style; };
    struct V {float4 pos [[position]]; float2 uv; float4 c;float4 data;float2 sz;};
    vertex V points(uint i [[vertex_id]],uint j [[instance_id]],constant float4 &bounds [[buffer(0)]],device Dot *dots [[buffer(1)]]){
      Dot k=dots[j];
      float2 u=float2(i&1,i>>1)*2.-1.;
      float2 delta=u*(k.rect.zw+float2(1.));
      float2 px=(k.rect.xy+delta-bounds.xy)/bounds.zw*2.-1.;
      return {float4(px.x,-px.y,0,1),delta,k.ink,k.style,k.rect.zw};
    }
    fragment float4 ink(V v [[stage_in]]){
      float2 u=v.uv;
      float r=v.sz.x;
      float aa=max(.13,fwidth(u.y)*.68);
      float a=0;
      float3 color=v.c.rgb;
      a=1.-smoothstep(r-aa,r+aa,length(u));
      a*=v.c.a;
      return float4(color*a,a);
    }
    """
  init() {
    device = MTLCreateSystemDefaultDevice()!
    queue = device.makeCommandQueue()!
    let lib = try! device.makeLibrary(source: Self.source, options: nil)
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = lib.makeFunction(name: "points")
    d.fragmentFunction = lib.makeFunction(name: "ink")
    let a = d.colorAttachments[0]!
    a.pixelFormat = .bgra8Unorm
    a.isBlendingEnabled = true
    a.sourceRGBBlendFactor = .one
    a.sourceAlphaBlendFactor = .one
    a.destinationRGBBlendFactor = .oneMinusSourceAlpha
    a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    pipeline = try! device.makeRenderPipelineState(descriptor: d)
  }
  func render(
    _ marks: [Dot], bounds: CGRect, into texture: MTLTexture, show: CAMetalDrawable? = nil
  ) {
    guard let cmd = queue.makeCommandBuffer() else { return }
    let pass = MTLRenderPassDescriptor()
    let a = pass.colorAttachments[0]!
    a.texture = texture
    a.loadAction = .clear
    a.storeAction = .store
    a.clearColor = MTLClearColorMake(0, 0, 0, 0)
    guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
    var b = SIMD4<Float>(
      Float(bounds.minX), Float(bounds.minY), Float(bounds.width), Float(bounds.height))
    if !marks.isEmpty,
      let dots = device.makeBuffer(
        bytes: marks, length: marks.count * MemoryLayout<Dot>.stride, options: .storageModeShared)
    {
      enc.setRenderPipelineState(pipeline)
      enc.setVertexBytes(&b, length: 16, index: 0)
      enc.setVertexBuffer(dots, offset: 0, index: 1)
      enc.drawPrimitives(
        type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: marks.count)
    }
    enc.endEncoding()
    if let show { cmd.present(show) }
    cmd.commit()
    if show == nil { cmd.waitUntilCompleted() }
  }
}
final class InkView: NSView {
  let engine = InkEngine()
  let surface = CAMetalLayer()
  var link: CADisplayLink?
  var brush = Brush()
  var stage = CGRect.zero
  var hiddenUntil = 0.0
  var now: Double { ProcessInfo.processInfo.systemUptime }
  override init(frame: NSRect) {
    super.init(frame: frame)
    surface.device = engine.device
    surface.pixelFormat = .bgra8Unorm
    surface.isOpaque = false
    surface.backgroundColor = NSColor.clear.cgColor
    surface.allowsNextDrawableTimeout = true
    layer = surface
    wantsLayer = true
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { fatalError() }
  func begin(_ box: WordBox) {
    let ear = brush.thought.ear  // 跨轮保留自适应响度，仅在内存中。
    brush = Brush()
    brush.thought.ear = ear
    brush.calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    brush.g = box
    brush.begin(box)
    brush.set(.starting, now)
    move(to: box)
    window?.orderFrontRegardless()
    let l = displayLink(target: self, selector: #selector(frameTick))
    l.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
    stopLink()
    link = l
    l.add(to: .main, forMode: .common)
    frameTick()
  }
  func move(to box: WordBox, scrolled: Bool = false) {
    brush.g = box
    // Leave the low-opacity tail room to expire after a multi-character update.
    let limit = NSScreen.screens.map { WordBox.flip($0.frame) }.reduce(CGRect.null) { $0.union($1) }
    var bounds = box.bounds.insetBy(dx: -box.em * 3.5, dy: -box.em)
    let flying = brush.thought.extent(now)
    if !flying.isNull { bounds = bounds.union(flying.insetBy(dx: -box.em * 2, dy: -box.em * 2)) }
    if brush.phase == .starting || brush.phase == .speaking || brush.phase == .gathering {
      // 收音时面板先铺满这一行。它盖得住就不动，否则每跳一次字，旧画面会跟着面板晃一帧
      if !box.viewport.isEmpty {
        bounds = bounds.union(
          CGRect(
            x: box.viewport.minX - box.em * 3, y: box.origin.y - box.em * 4,
            width: box.viewport.width + box.em * 4, height: box.em * 8))
      }
      if !stage.isEmpty && stage.contains(bounds.intersection(limit)) { return }
      bounds = bounds.insetBy(dx: 0, dy: -box.em * 2)
    }
    bounds = bounds.integral
    if scrolled {
      hiddenUntil = now + 0.085
      window?.alphaValue = 0
    }
    let span = bounds.intersection(limit)
    guard !span.isEmpty, span.width <= 7200, span.height <= 5000 else {
      window?.alphaValue = 0
      return
    }
    if span == stage { return }
    stage = span
    window?.setFrame(WordBox.flip(span), display: false)
    let scale = window?.backingScaleFactor ?? 2
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    surface.contentsScale = scale
    surface.drawableSize = CGSize(width: span.width * scale, height: span.height * scale)
    CATransaction.commit()
  }
  func finish(_ p: Brush.Phase) {
    brush.commands = false
    if brush.phase == .off || p == .off {
      stopLink()
      window?.orderOut(nil)
      let ear = brush.thought.ear
      brush = Brush()
      brush.thought.ear = ear
      return
    }
    brush.set(p, now)
  }
  func stopLink() {
    link?.invalidate()
    link = nil
  }
  @objc func frameTick() {
    let t = now
    let age = t - brush.since
    if (brush.phase == .fade && age > 0.75) || (brush.phase == .sent && age > 0.44)
      || (brush.phase == .undo && age > 0.75)
    {
      finish(.off)
      return
    }
    if t < hiddenUntil || stage.isEmpty { return }
    if window?.alphaValue == 0 { window?.alphaValue = 1 }
    guard let drawable = surface.nextDrawable() else { return }
    brush.frame(t)
    engine.render(brush.marks, bounds: stage, into: drawable.texture, show: drawable)
  }
}
