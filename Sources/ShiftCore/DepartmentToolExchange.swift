import Foundation

enum DepartmentToolExchange {
    struct Receipt: Codable, Sendable {
        let formID: String
        let id: String
        let values: [String:String]
    }

    static func read(_ text: String, for form: DepartmentToolForm) throws -> Receipt {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.utf8.count < 100_000, code.hasPrefix("DT1."),
              let data = Data(base64Encoded: String(code.dropFirst(4))),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              UUID(uuidString: receipt.id)?.uuidString.lowercased() == receipt.id,
              form.id == receipt.formID else { throw DepartmentToolError.mismatch }
        return Receipt(formID: form.id, id: receipt.id, values: try form.checked(receipt.values))
    }

    /// Only the form travels, never any collected data. Field labels are rendered as text.
    /// This file works locally in a browser with JavaScript. There is no submit endpoint.
    static func offlinePage(_ form: DepartmentToolForm) throws -> Data {
        try form.validate()
        let schema = try JSONEncoder().encode(form).base64EncodedString()
        let html = #"""
        <!doctype html><html lang="zh-CN"><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">
        <title>部门小工具 · 离线回执</title>
        <style>
        :root{color-scheme:light dark;--bg:#f3f6fc;--fg:#162542;--dim:#546582;--paper:white;--ink:#304aba;--button:#344cc1;--on:white;--edge:#bcc6de}
        @media(prefers-color-scheme:dark){:root{--bg:#0c162b;--fg:#eef3ff;--dim:#b4c2df;--paper:#182644;--ink:#b1c6ff;--button:#b7cbff;--on:#102253;--edge:#44567d}}
        *{box-sizing:border-box}body{margin:0 auto;max-width:620px;font:17px/1.5 -apple-system,system-ui,sans-serif;color:var(--fg);background:var(--bg);padding:32px 19px calc(32px + env(safe-area-inset-bottom));overflow-wrap:anywhere}
        h1{font-size:29px;margin:8px 0}h2{font-size:20px}p,small{font-size:15px;color:var(--dim)}b{color:var(--ink);font-size:14px}
        label{display:block;font-weight:550;margin:18px 0 6px}input,select,textarea,button{font:inherit;color:inherit;border:1px solid var(--edge);background:var(--paper);border-radius:14px;display:block;padding:13px 14px;width:100%;min-width:0;min-height:50px;max-width:100%}
        textarea{overflow-wrap:anywhere;font-size:16px}button{margin:20px 0 6px;font-weight:650;border:0;background:var(--button);color:var(--on);cursor:pointer}
        #back{background:transparent;color:var(--ink)}#error{color:#d0583a}#code{height:145px;font-family:monospace}aside{background:var(--paper);border-radius:18px;padding:16px}
        [hidden]{display:none!important}
        </style>
        <b>部门小工具　/　离线登记</b><h1 id="heading">请在浏览器中打开文件</h1>
        <p id="intro">如果文件预览不支持交互，请保存到本机并在浏览器中打开，或联系管理员代登记。</p>
        <form id="entry" autocomplete="off" hidden><div id="fields"></div><p id="error" role="alert"></p>
        <button type="submit">生成回执</button><small>本页不联网。生成后请将回执私发给收集人。</small></form>
        <aside id="result" hidden><h2>回执已生成，尚未交给收集人</h2>
        <p>回执包含你填写的全部内容，未经加密。仅私发给可信收集人，请勿发到群聊。离线回执无法验证提交人身份。</p>
        <textarea id="code" aria-label="回执" readonly></textarea><button id="copy">复制回执</button><p id="status" role="status"></p>
        <button id="back">返回修改</button></aside>
        <script>
        (function(){
        'use strict';
        const el=id=>document.getElementById(id);
        const schema=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('\#(schema)'),c=>c.charCodeAt(0))));
        const end=schema.deadline*1000;
        el('heading').textContent=schema.title;
        function active(){
          if(Date.now()<end)return true;
          el('intro').textContent='收集已截止，请联系发起人。';el('entry').hidden=true;return false;
        }
        if(!active())return;
        el('intro').textContent='截止 '+new Date(end).toLocaleString('zh-CN')+'（设备时间）';
        schema.fields.forEach(f=>{
          const label=document.createElement('label');label.htmlFor=f.id;label.textContent=f.label+(f.required?'':'（可选）');
          const input=document.createElement(f.kind==='choice'?'select':'input');input.id=f.id;input.required=f.required;
          if(f.kind==='choice'){input.add(new Option('请选择',''));f.options.forEach(v=>input.add(new Option(v,v)))}
          else if(f.kind==='date'){input.type='date';input.min='1900-01-01';input.max='2199-12-31'}
          else {input.maxLength=500;if(f.kind==='number'){input.inputMode='decimal';input.placeholder='最多两位小数'}}
          el('fields').append(label,input);
        });
        el('entry').hidden=false;
        let receiptID;
        el('entry').onsubmit=e=>{
          e.preventDefault();if(!active())return;
          const values={};
          for(const f of schema.fields){
            const control=el(f.id),v=control.value.trim();
            if((f.required&&!v)||(f.kind==='number'&&v&&!/^(0|[1-9][0-9]{0,5})(\.[0-9]{1,2})?$/.test(v))){
              el('error').textContent=f.kind==='number'?'请输入 0 至 999999.99 范围内的数字':'请检查必填项';control.focus();return;
            }
            values[f.id]=v;
          }
          for(const pair of [['开始日期','结束日期'],['借用日期','归还日期']]){
            const [a,b]=pair.map(label=>schema.fields.find(f=>f.kind==='date'&&f.label===label));
            if(a&&b&&values[a.id]&&values[b.id]&&values[a.id]>values[b.id]){el('error').textContent='结束日期不能早于开始日期';el(b.id).focus();return}
          }
          const random=()=>crypto.getRandomValues(new Uint8Array(1))[0]&15;
          if(!receiptID)receiptID='xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g,c=>(c==='x'?random():8|(random()&3)).toString(16));
          const bytes=new TextEncoder().encode(JSON.stringify({formID:schema.id,id:receiptID,values}));
          let binary='';for(const byte of bytes)binary+=String.fromCharCode(byte);
          el('code').value='DT1.'+btoa(binary);el('status').textContent='';el('entry').hidden=true;el('result').hidden=false;window.scrollTo(0,0);
        };
        el('copy').onclick=async()=>{
          const code=el('code');code.focus();code.select();code.setSelectionRange(0,code.value.length);
          let ok=false;
          try{await navigator.clipboard.writeText(code.value);ok=true}catch{try{ok=document.execCommand('copy')}catch{}}
          el('status').textContent=ok?'已复制，请私发给收集人。':'请长按回执并选择全部复制。';
        };
        el('back').onclick=()=>{el('result').hidden=true;el('error').textContent='';if(active())el('entry').hidden=false};
        })();
        </script></html>
        """#
        return Data(html.utf8)
    }

    /// Explicit cell types retain leading zeros in IDs and force all untrusted text to
    /// inline strings, even strings starting with formula syntax.
    static func excel(_ revision: DepartmentToolRevision) -> Data {
        typealias Cell = (text: String, number: Bool)
        func escaped(_ raw: String) -> String {
            raw.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        func sheet(_ labels: [String], _ rows: [[Cell]]) -> String {
            let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            let last = letters[labels.count - 1]
            let area = "A1:\(last)\(rows.count + 1)"
            var xml = """
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="\(area)"/>
            <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
            <cols><col min="1" max="\(labels.count)" width="24" customWidth="1"/></cols><sheetData>
            """
            for (i,row) in ([labels.map { ($0, false) }] + rows).enumerated() {
                xml += "<row r=\"\(i+1)\">"
                for (j,cell) in row.enumerated() {
                    let ref = "\(letters[j])\(i+1)"
                    if cell.1 && !cell.0.isEmpty && cell.0 != "—" {
                        xml += "<c r=\"\(ref)\"><v>\(escaped(cell.0))</v></c>"
                    } else {
                        xml += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escaped(cell.0))</t></is></c>"
                    }
                }
                xml += "</row>"
            }
            return xml + "</sheetData><autoFilter ref=\"\(area)\"/></worksheet>"
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let fields = revision.form.fields
        let detail: [[Cell]] = revision.records.map { item in
            let at = Date(timeIntervalSince1970: TimeInterval(item.entry.createdAt))
            let prefix: [Cell] = [(item.status.rawValue,false), (item.channel.rawValue,false), (formatter.string(from: at),false)]
            return prefix + fields.map { (item.entry.values[$0.id] ?? "", $0.kind == .number) } +
                [(item.decisions.last?.comment ?? "", false)]
        }
        let summary = revision.totals.map { [($0.label,false), ($0.value,true)] }
        let ledger: [[Cell]] = revision.records.flatMap { item in
            item.decisions.map { change in
                [(item.id,false), (change.status.rawValue,false), (formatter.string(from: change.at),false), (change.comment,false)]
            }
        }
        let titles = ["登记明细","审批统计","审批记录"]
        let sheets = [
            sheet(["进度","来源","登记时间（北京）"] + fields.map(\.label) + ["最近审批意见","记录编号"],
                  zip(detail, revision.records).map { $0 + [($1.id, false)] }),
            sheet(["指标 · 数字和单选仅统计已通过记录","结果"],summary),
            sheet(["记录编号","状态","审批时间（北京）","意见"],ledger)
        ]
        let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
        let ns = "http://schemas.openxmlformats.org/package/2006/relationships"
        var types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        var book = "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(relations.dropLast())\"><sheets>"
        var refs = "<Relationships xmlns=\"\(ns)\">"
        let root = "<Relationships xmlns=\"\(ns)\"><Relationship Id=\"rId1\" Type=\"\(relations)officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
        var files = [("_rels/.rels",Data(root.utf8))]
        for n in 1...sheets.count {
            types += "<Override PartName=\"/xl/worksheets/sheet\(n).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            book += "<sheet name=\"\(titles[n-1])\" sheetId=\"\(n)\" r:id=\"rId\(n)\"/>"
            refs += "<Relationship Id=\"rId\(n)\" Type=\"\(relations)worksheet\" Target=\"worksheets/sheet\(n).xml\"/>"
            files.append(("xl/worksheets/sheet\(n).xml",Data(sheets[n-1].utf8)))
        }
        files.append(("[Content_Types].xml",Data((types + "</Types>").utf8)))
        files.append(("xl/workbook.xml",Data((book + "</sheets></workbook>").utf8)))
        files.append(("xl/_rels/workbook.xml.rels",Data((refs + "</Relationships>").utf8)))
        return WuMindPPTXExporter.storedZIP(files)
    }
}
