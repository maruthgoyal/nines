import shutil
P=__file__.rsplit('/',1)[0]
shutil.copy(P+'/RoadText.swift','App/Core/RoadText.swift'); shutil.copy(P+'/RoadView.swift','App/Features/Plan/RoadView.swift')
def ed(f,rs):
    s=open(f).read()
    for x,y in rs:
        assert s.count(x)==1,(f,x,s.count(x)); s=s.replace(x,y)
    open(f,'w').write(s)
ed('App/Core/RoadWeeks.swift',[('''    /// From the first thing on the road''','''    /// No more than `most` weeks, with today among them.
    func around(_ most: Int) -> RoadWeeks {
        guard weeks.count > most else { return self }
        let at = now ?? (weeks[0].start > today ? 0 : weeks.count - 1), from = min(max(0, at - most / 2), weeks.count - most)
        var out = self
        out.weeks = Array(weeks[from..<from + most])
        out.now = now.map { $0 - from }
        return out
    }

    /// From the first thing on the road''')])
ed('App/Features/Plan/PlanView.swift',[
('''            MealsRow().padding(.horizontal, Space.page)
''','''            VStack(spacing: 10) { MealsRow(); RoadCard() }.padding(.horizontal, Space.page)
'''),
('''        let p = app.store.pieces(on: d), w = p.lazy.compactMap { $0.commitment.workoutID }.compactMap(app.store.workout).first
        let name = w?.title.label() ??''','''        let p = app.store.pieces(on: d), train = p.lazy.compactMap { q in app.store.workout(for: q.commitment, on: d).map { (q.commitment, $0) } }.first, w = train?.1
        let planned = train.flatMap { app.store.plan?.planned($0.0.id, on: d) }
        let name = (planned?.title ?? w?.title)?.label() ??'''),
('''        let detail = (p.isEmpty ? "A day off" : "\\(p.count) promise\\(p.count == 1 ? "" : "s")")''','''        let detail = (p.isEmpty ? "A day off" : planned?.outline?.glance(Limit.line) ?? "\\(p.count) promise\\(p.count == 1 ? "" : "s")")'''),
('''        if let w = app.store.workout(id) {''','''        if let w = app.store.workout(id) ?? app.store.plan?.sessions?.first(where: { PlannedSession.prefix + $0.id == id }).flatMap(app.store.workout(of:)) {'''),
])
