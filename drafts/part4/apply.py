import shutil
P=__file__.rsplit('/',1)[0]
shutil.copy(P+'/CardioMovements.swift','App/Figure/CardioMovements.swift')
def ed(f,rs):
    s=open(f).read()
    for x,y in rs:
        assert s.count(x)==1,(f,x,s.count(x)); s=s.replace(x,y)
    open(f,'w').write(s)
ed('App/Figure/Movements.swift',[
('    var airborne: Set<Int> = []\n','    var airborne: Set<Int> = []\n    /// Goes round at one speed and never stops, like pedalling. Its keys are close together.\n    var cycles = false\n'),
('        if !through.isEmpty { return curve(at: time) }\n        var t = ','''        if cycles {
            let n = keys.count, x = Float(time.truncatingRemainder(dividingBy: Double(duration))) / duration * Float(n), i = min(Int(x), n - 1)
            return .mix(keys[(i + n - 1) % n].pose, keys[i].pose, x - Float(i))
        }
        if !through.isEmpty { return curve(at: time) }
        var t = '''),
('mobility + conditioning + gentle','mobility + conditioning + cardio + gentle'),
])
ed('App/Figure/DrillCheck.swift',[
('* (m.through.contains(i) || m.through.contains(from) ? 1.2 : 1.875)','* (m.cycles ? 1 : m.through.contains(i) || m.through.contains(from) ? 1.2 : 1.875)'),
('            if down(a), down(b) { continue }\n','            if down(a), down(b) { continue }\n            // Walking on the spot, the ground goes by under the feet.\n            if m.cycles { continue }\n'),
])
ed('Tools/figure.sh',[('App/Figure/GentleMovements.swift','App/Figure/GentleMovements.swift App/Figure/CardioMovements.swift')])
