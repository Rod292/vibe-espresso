import SwiftUI

struct ExtractionPlot: View {
    @Environment(Hub.self) private var hub
    let shot: Shot
    var compact = false
    @State private var cursor: Int?
    @State private var compare = false

    var body: some View {
        let trace = ExtractionTrace(shot)
        let best = compact ? nil : hub.benchmark(for:shot)
        let reference = compare ? best.map(ExtractionTrace.init) : nil
        let index = cursor.map { min(max(0,$0),trace.duration) }
        let complete = shot.partial != true && shot.manual != true
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(L("Poids","Weight")+" · g").font(.mono(12,bold:true))
                Spacer()
                if let goal = trace.goal {
                    Text(L("Cible ","Target ")+fr(goal)+" g · "+fr(trace.timeRange.lowerBound,0)+"–"+fr(trace.timeRange.upperBound,0)+" s")
                        .font(.mono(11)).minimumScaleFactor(0.75)
                }
            }
            TracePanel(trace:trace,reference:reference,flow:false,index:index)
                .frame(height:compact ? 110 : 150)
            if !compact && complete {
                HStack {
                    Text(L("Débit moyen / s","1 s average flow")+" · g/s").font(.mono(12,bold:true))
                    Spacer()
                    if let peak = shot.fm, peak > 0 {
                        Text(L("Pic mesuré ","Measured peak ")+fr(peak,2)).font(.mono(11))
                    }
                }
                TracePanel(trace:trace,reference:reference,flow:true,index:index)
                    .frame(height:108)
            }
            if let i = index {
                let info = complete && i > 0 ? "   ·   "+fr(trace.flow[i])+" g/s" : ""
                Button { cursor = nil } label: {
                    HStack {
                        Text("\(i) s   ·   "+fr(trace.mass[i])+" g"+info).font(.mono(13,bold:true))
                        Spacer()
                        Image(systemName:"xmark.circle.fill")
                    }.frame(minHeight:40)
                }.accessibilityHint(L("Fermer la lecture","Close reading"))
            } else if complete {
                HStack(spacing:6) {
                    if let stop = trace.stop {
                        Circle().fill(Color.accent).frame(width:8,height:8)
                        Text(L("Arrêt ","Stop ")+fr(stop)+" s")
                    }
                    Spacer()
                    if let first = trace.firstDrop {
                        Text(L("1re goutte ≈ ","First drop ≈ ")+String(first)+" s")
                    }
                }.font(.mono(11))
            } else {
                Text(L("Pesée incomplète · tracé indicatif","Partial reading · approximate trace")).font(.footnote)
            }
            if !compact {
                Text(complete ? L("Glisse sur le tracé pour lire les valeurs. Les pointillés indiquent les dernières gouttes.", "Drag across the plot to read values. Dots show drips after pump stop.") : L("La comparaison et le débit nécessitent une pesée complète.","Flow and comparison require a full reading."))
                    .font(.footnote).foregroundStyle(Color.mute)
            }
            if let best, !compact {
                Toggle(isOn:$compare) {
                    Text(L("Comparer à ma référence","Compare with my benchmark")).font(.bodyText(16))
                }.tint(.accent)
                if compare {
                    let date = best.date?.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened).locale(Lang.locale)) ?? ""
                    let stars = hub.rating(best)
                    Text("– –  "+date+(stars > 0 ? " · \(stars)/5" : "")+"\n"+best.summary)
                        .font(.mono(12)).foregroundStyle(Color.mute)
                }
            }
        }
        .onChange(of:shot.t) { _,_ in cursor = nil; compare = false }
        .environment(\.curveCursor,$cursor)
    }
}

private struct CursorKey: EnvironmentKey {
    static let defaultValue: Binding<Int?> = .constant(nil)
}
private extension EnvironmentValues {
    var curveCursor: Binding<Int?> {
        get { self[CursorKey.self] }
        set { self[CursorKey.self] = newValue }
    }
}

private struct TracePanel: View {
    let trace: ExtractionTrace
    let reference: ExtractionTrace?
    let flow: Bool
    let index: Int?
    @Environment(\.curveCursor) private var selected

    var body: some View {
        GeometryReader { geo in
            let width = max(1,geo.size.width-44)
            let tMax = max(45,ceil(max(Double(max(trace.duration,reference?.duration ?? 0)),trace.timeRange.upperBound+1)/5)*5)
            Canvas { ctx,size in
                let h = size.height - 27
                let main = flow ? trace.flow : trace.mass
                let ref = flow ? reference?.flow : reference?.mass
                let high = max(main.max() ?? 0,ref?.max() ?? 0)
                let yMax = flow ? max(2,ceil(high/2)*2) : max(40,ceil((max(high,trace.goal ?? 0)+1)/10)*10)
                func x(_ t:Double) -> CGFloat { 30+width*t/tMax }
                func y(_ v:Double) -> CGFloat { 6+h*(1-min(1,max(0,v/yMax))) }
                func line(_ p:CGPoint,_ q:CGPoint,_ color:Color,_ weight:CGFloat=1,_ dash:[CGFloat]=[]) {
                    var path = Path()
                    path.move(to:p); path.addLine(to:q)
                    ctx.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:weight,lineCap:.round,dash:dash))
                }
                func dot(_ p:CGPoint,_ color:Color,_ radius:CGFloat) {
                    ctx.fill(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)),with:.color(color))
                }
                func label(_ text:String,_ a:CGFloat,_ b:CGFloat,_ anchor:UnitPoint) {
                    ctx.draw(Text(verbatim:text).font(.mono(10)).foregroundColor(.mute),at:CGPoint(x:a,y:b),anchor:anchor)
                }
                let left=x(trace.timeRange.lowerBound),right=x(trace.timeRange.upperBound)
                ctx.fill(Path(CGRect(x:left,y:6,width:right-left,height:h)),with:.color(Color.ink.opacity(0.09)))
                for v in [0,yMax/2,yMax] {
                    line(CGPoint(x:30,y:y(v)),CGPoint(x:x(tMax),y:y(v)),Color.ink.opacity(v==0 ? 0.4 : 0.14))
                    label(fr(v,0),24,y(v),.trailing)
                }
                let strideSize = max(10,ceil(tMax*36/width/5)*5)
                for t in stride(from:0.0,through:tMax,by:strideSize) {
                    label(fr(t,0)+(t+strideSize>tMax ? " s" : ""),x(t),size.height-7,.center)
                }
                if !flow, let goal = trace.goal {
                    line(CGPoint(x:30,y:y(goal)),CGPoint(x:x(tMax),y:y(goal)),.accent,1,[4,4])
                }
                if let ref,ref.count > 1 {
                    var path = Path()
                    for (i,v) in ref.enumerated() {
                        let p = CGPoint(x:x(Double(i)),y:y(v))
                        if i==0 { path.move(to:p) } else { path.addLine(to:p) }
                    }
                    ctx.stroke(path,with:.color(.mute),style:StrokeStyle(lineWidth:1.75,dash:[6,4]))
                }
                let end = trace.stop ?? Double(trace.duration)
                func point(_ time:Double,_ value:Double) -> CGPoint { CGPoint(x:x(time),y:y(value)) }
                for i in 1..<main.count {
                    let a = Double(i-1), b = Double(i)
                    let p = point(a,main[i-1]), q = point(b,main[i])
                    let mid = point(end,main[i-1]+(main[i]-main[i-1])*(end-a))
                    if a < end { line(p,b <= end ? q : mid,.ink,2.6) }
                    if b > end { line(a >= end ? p : mid,q,.ink,2,[1,4]) }
                }
                if let t = trace.stop, !flow {
                    let p = point(t,trace.massAt(t))
                    dot(p,.paper,6); dot(p,.accent,4)
                }
                if let i=index {
                    let p = point(Double(i),main[i])
                    line(CGPoint(x:p.x,y:6),CGPoint(x:p.x,y:y(0)),.accent)
                    dot(p,.paper,6); dot(p,.accent,4)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance:5).onChanged { v in
                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                selected.wrappedValue = min(trace.duration,max(0,Int(((v.location.x-30)*tMax/width).rounded())))
            })
            .onTapGesture { p in
                selected.wrappedValue = min(trace.duration,max(0,Int(((p.x-30)*tMax/width).rounded())))
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(flow ? L("Débit moyen","Average flow") : L("Poids en tasse","Cup weight"))
            .accessibilityValue(Text("\(index ?? 0) s · "+fr((flow ? trace.flow : trace.mass)[index ?? 0])+(flow ? " g/s" : " g")))
            .accessibilityAdjustableAction { direction in
                selected.wrappedValue = min(trace.duration,max(0,(index ?? 0)+(direction == .increment ? 1 : -1)))
            }
        }
    }
}
