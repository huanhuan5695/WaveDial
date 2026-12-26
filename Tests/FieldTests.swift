import Foundation

private final class FakePatrol:PatrolSource {
    let prefs=Preferences()
    var sweeps=0,reads=0
    let freq=VoiceBand.air.hz(11)
    func spectrum(_ center:Int,low:Bool)throws->[Float]{
        sweeps+=1
        var db=[Float](repeating:-87,count:Int(RX_FFT))
        if sweeps<=2{
            let bin=Int(RX_FFT)/2+Int((Double(freq-center)*Double(RX_FFT)/Double(RX_RATE)).rounded())
            db[bin] = -63
        }
        return db
    }
    func readBlock(_ data:inout [UInt8])throws{
        reads+=1
        data=[UInt8](repeating:128,count:data.count)
    }
}
extension Checks {
    static func fieldTests() throws{
        // Published illustrative messages, Junzi Sun, The 1090 MHz Riddle.
        func bytes(_ hex:String)->[UInt8]{
            let a=Array(hex)
            return stride(from:0,to:a.count,by:2).map{UInt8(String(a[$0...($0+1)]),radix:16)!}
        }
        let even=bytes("8D40621D58C382D690C8AC2863A7")
        let odd=bytes("8D40621D58C386435CC412692AD6")
        let speed=AirMessage(bytes("8D485020994409940838175B284F"))!
        let name=AirMessage(bytes("8D4840D6202CC371C32CE0576098"))!
        precondition(name.callsign=="KLM1023" && speed.address==0x485020)
        precondition(abs(speed.velocity!.knots-159.2)<0.1 && abs(speed.velocity!.course!-182.88)<0.1)
        var broken=even;broken[3] ^= 8
        precondition(AirMessage(broken)==nil && AirMessage([])==nil)
        let now=Date()
        var traffic=AirTraffic()
        traffic.add(AirMessage(odd)!,at:now)
        precondition(traffic.aircraft[0x40621d]?.position==nil)
        traffic.add(AirMessage(even)!,at:now.addingTimeInterval(1))
        let fix=traffic.aircraft[0x40621d]!
        precondition(fix.altitude==38000 && abs(fix.position!.lat-52.257202)<0.00001 && abs(fix.position!.lon-3.919373)<0.00001)
        precondition(traffic.snapshot(at:now.addingTimeInterval(32)).first?.position==nil)
        precondition(traffic.snapshot(at:now.addingTimeInterval(62)).isEmpty)
        traffic.add(AirMessage(even)!,at:now)
        traffic.add(AirMessage(odd)!,at:now.addingTimeInterval(11))
        precondition(traffic.aircraft[0x40621d]?.position==nil)
        func modulate(_ message:[UInt8])->[UInt8]{
            var iq=[UInt8](repeating:128,count:480)
            for i in [0,2,7,9]{iq[i*2]=208}
            for i in 0..<112{
                let j=message[i/8] & (1<<(7-i%8)) != 0 ? 0:1
                iq[(16+2*i+j)*2]=215
            }
            return iq
        }
        let data=modulate(even)+modulate(broken)+modulate(odd)
        for split in [2,18,22,32,264,478,480,972,1124,1438]{
            var stream=AirDecoder(),target=AirTraffic()
            try stream.ingest(Array(data[..<split]),at:now,into:&target)
            try stream.ingest(Array(data[split...]),at:now.addingTimeInterval(1),into:&target)
            precondition(target.frames==2 && target.aircraft.count==1 && target.aircraft[0x40621d]?.position != nil)
        }
        print("PASS ADS-B IQ splits, corrupted frame rejection, callsign, CPR position, altitude, speed, heading and stale data")
        for band in VoiceBand.allCases{
            let cfg=band.configured(Preferences())
            precondition(cfg.scanStep==band.step && cfg.scanRange==band.start...band.end)
            precondition(band.windows.flatMap{Array($0)}==Array(0..<band.count))
            precondition(band.hz(band.count-1)==band.end && band.mode.widths.contains(band.width))
            for w in band.windows{
                let c=band.center(w,pass:0)
                for i in [w.lowerBound,w.upperBound-1]{
                    let hz=band.hz(i)
                    var db=[Float](repeating:-80,count:8192)
                    precondition(band.contrast(db,center:c,hz:hz)<5)
                    db[4096+Int((Double(hz-c)*8192/2400000).rounded())] = -60
                    precondition(band.contrast(db,center:c,hz:hz)>=20)
                    precondition(band.contrast(db,center:c,hz:hz+band.step)<5)
                }
            }
        }
        var options=PatrolOptions()
        var gate=HoldGate(now:0)
        precondition(gate.advance(score:10,now:1,options:options))
        precondition(gate.advance(score:1,now:2.9,options:options))
        precondition(!gate.advance(score:1,now:3.1,options:options))
        precondition(!gate.advance(score:20,now:46,options:options))
        for mute in [true,false]{
            options.muted=mute
            let fake=FakePatrol()
            var events=[String](),cancelled=false
            try Patrol(options:options).run(fake,cancelled:{cancelled},skip:{fake.reads==2}){e in
                switch e {
                case .listening(let hz,_,let dsp):
                    precondition(hz==fake.freq && (dsp==nil)==mute);events.append("lock")
                case .released:events.append("release")
                case .measured(_,let scores,_):
                    if scores.count>1 {events.append("measure");if fake.sweeps>2{cancelled=true}}
                }
            }
            precondition(events==["measure","lock","release","measure"])
        }
        let hour=ActivityHour.stamp(now)
        var h=ActivityHour(.air,hour:hour)
        h.add(start:1,scores:[20,4,16],threshold:12)
        h.add(start:1,scores:[0,4,18],threshold:12)
        let url=URL(fileURLWithPath:".build/field-\(UUID().uuidString).sqlite")
        defer{try? FileManager.default.removeItem(at:url)}
        do{
            let lib=try Library(url:url)
            try lib.saveActivity(h);try lib.saveActivity(h)
            try lib.saveActivity(ActivityHour(.two,hour:hour-24))
            try lib.favorite(Preferences())
        }
        let store=try Library(url:url),dataHours=try store.activity()
        let lines=HeatLine.rows(dataHours,band:.air,now:now)
        precondition(dataHours.count==1 && lines.count==3)
        precondition(lines[0].occupancy==1 && lines[1].values[23]==0.5 && lines[2].values[23]==0 && lines[0].values[22]==(-1))
        try store.clearActivity()
        let empty=try store.activity()
        precondition(empty.isEmpty && store.all.first?.favorite==true)
        print("PASS voice presets and grids, signal/adjacent rejection, hold, skip, resume, muted and DSP, heat occupancy, retention, reopen and clear")
    }
    // A short muted run for an idle device. No audio output, IQ storage or station writes.
    static func fieldUSB()throws{
        for band in VoiceBand.allCases{
            let dev=try Dongle(Preferences())
            var options=PatrolOptions();options.band=band;options.muted=true
            let start=Date()
            var samples=0,locks=0,rounds=0
            try Patrol(options:options).run(dev,cancelled:{Date().timeIntervalSince(start)>4 || rounds>=2},skip:{true}){state in
                switch state {
                case .measured(_,let scores,let pass):samples+=scores.count;rounds=pass
                case .listening(_,_,let dsp):precondition(dsp==nil);locks+=1
                case .released:break
                }
            }
            guard samples>=band.count else{throw RadioError("守听未遍历全段")}
            print("PASS",band.rawValue,samples,"observations, confirmed",locks)
        }
        let dev=try Dongle(Preferences()),start=Date()
        var frames=0,planes=0,positions=0,speeds=0
        try dev.receiveAircraft(cancelled:{Date().timeIntervalSince(start)>12}){list,count in
            frames=count;planes=list.count;positions=list.filter{$0.position != nil}.count;speeds=list.filter{$0.knots != nil}.count
        }
        print("ADS-B frames",frames,"aircraft",planes,"positions",positions,"speeds",speeds)
    }
}
