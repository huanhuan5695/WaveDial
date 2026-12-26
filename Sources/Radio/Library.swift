import Foundation
import SQLite3

struct Station: Identifiable, Codable {
    var key:String
    var id:String {key}
    var bandID:String
    var hz:Int
    var modulation:String
    var width:Int
    var step:Int
    var name=""
    var favorite=false
    var rds:String?
    var badge:String?
    var artwork:Data?
    var transmitter:Site?
    var firstSeen=Date()
    var lastSeen:Date?
    var score:Float?
    var report:Reception?
    var heard=false
    var tuning:Tuning { Tuning(hz,Mode(rawValue:modulation) ?? .wfm,step,width) }
    static func id(_ band:Band,_ t:Tuning)->String{"\(band.id)|\(t.hz)|\(t.mode.rawValue)"}
    init(band:Band,tuning:Tuning){
        key=Station.id(band,tuning);bandID=band.id;hz=tuning.hz;modulation=tuning.mode.rawValue
        width=tuning.width;step=tuning.step
    }
}

struct ScanLog: Codable {
    var bandID:String
    var modulation:String
    var lower:Int
    var upper:Int
    var completed:Date
    var stationKeys:[String]
    var precise:Bool?
    var deep:Bool?
}

final class Library {
    private let db:OpaquePointer
    private(set) var all:[Station]=[]
    private var latest:[String:Set<String>]=[:]
    static func defaultURL()throws -> URL {
        let dir=URL.applicationSupportDirectory.appending(path:"ClassicRadio")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir.appending(path:"Radio.sqlite")
    }
    init(memory:Bool=false,url:URL?=nil)throws{
        var handle:OpaquePointer?
        let path=memory ? ":memory:" : try (url ?? Self.defaultURL()).path
        guard sqlite3_open(path,&handle)==SQLITE_OK,let handle else{
            if let handle{sqlite3_close(handle)}
            throw RadioError("无法打开台库 \(path)")
        }
        db=handle
        sqlite3_busy_timeout(db,1500)
        try exec("CREATE TABLE IF NOT EXISTS stations(id TEXT PRIMARY KEY, data BLOB NOT NULL)")
        try exec("CREATE TABLE IF NOT EXISTS scans(id INTEGER PRIMARY KEY, band TEXT NOT NULL, data BLOB NOT NULL)")
        try exec("CREATE INDEX IF NOT EXISTS scans_band ON scans(band,id)")
        try exec("CREATE TABLE IF NOT EXISTS listening(id TEXT PRIMARY KEY, data BLOB NOT NULL)")
        try exec("CREATE TABLE IF NOT EXISTS signal(station TEXT, stamp INTEGER DEFAULT (unixepoch()), data BLOB NOT NULL)")
        try exec("CREATE INDEX IF NOT EXISTS signal_lookup ON signal(station,stamp)")
        try exec("CREATE INDEX IF NOT EXISTS signal_expiry ON signal(stamp)")
        try exec("CREATE TABLE IF NOT EXISTS activity(id TEXT PRIMARY KEY, data BLOB NOT NULL)")
        try expireActivity()
        try exec("DELETE FROM signal WHERE stamp<unixepoch()-86400")
        all=try read(Station.self,"SELECT data FROM stations")
        sortRows()
        for entry in try read(ScanLog.self,"SELECT data FROM scans WHERE id IN (SELECT max(id) FROM scans GROUP BY band)") {
            latest[entry.bandID]=Set(entry.stationKeys)
        }
    }
    deinit{sqlite3_close(db)}
    private var failure:RadioError{RadioError("台库错误 · "+String(cString:sqlite3_errmsg(db)))}
    private func exec(_ sql:String)throws{
        guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else{throw failure}
    }
    private func statement(_ sql:String)throws->OpaquePointer{
        var stmt:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK,let stmt else{throw failure}
        return stmt
    }
    private func read<T:Decodable>(_ type:T.Type,_ sql:String,key:String?=nil)throws->[T]{
        let stmt=try statement(sql);defer{sqlite3_finalize(stmt)}
        if let key{
            let copy=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt,1,key,-1,copy)==SQLITE_OK else{throw failure}
        }
        var list=[T]()
        while true{
            let result=sqlite3_step(stmt)
            if result==SQLITE_DONE{return list}
            guard result==SQLITE_ROW,let bytes=sqlite3_column_blob(stmt,0) else {throw failure}
            let data=Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,0)))
            list.append(try JSONDecoder().decode(type,from:data))
        }
    }
    private func write(_ sql:String,key:String,data:Data?=nil)throws{
        let stmt=try statement(sql);defer{sqlite3_finalize(stmt)}
        let copy=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt,1,key,-1,copy)==SQLITE_OK else{throw failure}
        if let data{
            let rc=data.withUnsafeBytes{sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32($0.count),copy)}
            guard rc==SQLITE_OK else{throw failure}
        }
        guard sqlite3_step(stmt)==SQLITE_DONE else {throw failure}
    }
    private func sortRows(){
        all.sort{$0.hz==$1.hz ? $0.modulation<$1.modulation:$0.hz<$1.hz}
    }
    private func upsert(_ s:Station)throws{
        try write("INSERT OR REPLACE INTO stations(id,data) VALUES(?,?)",key:s.key,data:JSONEncoder().encode(s))
    }
    func lastKeys(_ band:Band)->Set<String>?{latest[band.id]}
    @discardableResult func merge(_ hits:[Hit],prefs:Preferences)throws -> Int {
        let band=prefs.band,range=prefs.scanRange,date=Date()
        var updated=Dictionary(uniqueKeysWithValues:all.map{($0.key,$0)})
        var newCount=0,keys=Set<String>(),dirty=Set<String>()
        for s in all where s.bandID==band.id && s.modulation==prefs.current.mode.rawValue && range.contains(s.hz) {
            updated[s.key]?.heard=false;dirty.insert(s.key)
        }
        for h in hits where range.contains(h.hz) {
            var t=prefs.current;t.hz=h.hz
            let key=Station.id(band,t)
            if updated[key]==nil{newCount+=1}
            var s=updated[key] ?? Station(band:band,tuning:t)
            s.heard=true;s.lastSeen=date;s.score=h.score;s.report=h.report
            updated[key]=s;keys.insert(key);dirty.insert(key)
        }
        let log=ScanLog(bandID:band.id,modulation:prefs.current.mode.rawValue,lower:range.lowerBound,upper:range.upperBound,completed:date,stationKeys:Array(keys),precise:prefs.precise,deep:prefs.deepScan)
        try exec("BEGIN IMMEDIATE")
        do{
            for key in dirty{if let s=updated[key]{try upsert(s)}}
            try write("INSERT INTO scans(band,data) VALUES(?,?)",key:band.id,data:JSONEncoder().encode(log))
            try exec("COMMIT")
        }catch{try? exec("ROLLBACK");throw error}
        all=Array(updated.values);sortRows();latest[band.id]=keys
        return newCount
    }
    func favorite(_ prefs:Preferences)throws{
        var s=all.first{$0.key==Station.id(prefs.band,prefs.current)} ?? Station(band:prefs.band,tuning:prefs.current)
        s.favorite.toggle()
        if s.favorite{s.width=prefs.current.width;s.step=prefs.current.step}
        try save(s)
    }
    func save(_ s:Station)throws{
        try upsert(s)
        if let i=all.firstIndex(where:{$0.key==s.key}){all[i]=s}
        else{all.append(s);sortRows()}
    }
    func delete(_ s:Station)throws{
        try write("DELETE FROM stations WHERE id=?",key:s.key)
        all.removeAll{$0.key==s.key}
    }

    func journal() throws ->[Listening]{
        try read(Listening.self,"SELECT data FROM listening ORDER BY rowid DESC")
    }
    func record(_ log:Listening)throws{
        try write("INSERT INTO listening(id,data) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data",key:log.id,data:JSONEncoder().encode(log))
    }
    func sample(_ reading:Reading,key:String)throws{
        try write("INSERT INTO signal(station,data) VALUES(?,?)",key:key,data:JSONEncoder().encode(reading))
        try exec("DELETE FROM signal WHERE stamp<unixepoch()-86400")
    }
    func signal(_ key:String)throws->[Reading]{
        try read(Reading.self,"SELECT data FROM signal WHERE station=? AND stamp>=unixepoch()-86400 ORDER BY stamp,rowid",key:key)
    }
    private func expireActivity()throws{
        try exec("DELETE FROM activity WHERE CAST(id AS INTEGER)<CAST(unixepoch()/3600 AS INTEGER)-23")
    }
    func activity()throws->[ActivityHour]{
        try expireActivity()
        return try read(ActivityHour.self,"SELECT data FROM activity ORDER BY id")
    }
    func saveActivity(_ hour:ActivityHour)throws{
        try write("INSERT OR REPLACE INTO activity(id,data) VALUES(?,?)",key:hour.id,data:JSONEncoder().encode(hour))
        try expireActivity()
    }
    func clearActivity()throws{try exec("DELETE FROM activity")}
    func clearJournal()throws{
        try exec("BEGIN IMMEDIATE")
        do{try exec("DELETE FROM listening");try exec("DELETE FROM signal");try exec("COMMIT")}
        catch{try? exec("ROLLBACK");throw error}
    }
}
