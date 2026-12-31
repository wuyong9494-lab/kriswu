import Foundation
import XCTest
@testable import ShiftCore

final class DutyDepartmentToolTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDepartmentToolsMapRequestLocallyWithoutSendingOriginalOrPersonalFields() throws {
        let request = "加班统计 匿名 备注 工号 敏感文字不应外传"
        let template = DepartmentToolTemplate.matching(request)
        XCTAssertEqual(template, .overtime)
        let form = DepartmentToolForm(template: template, request: request, now: now)
        try form.validate(openingAt: Int(now.timeIntervalSince1970))
        let data = try JSONEncoder().encode(form)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("敏感"))
        XCTAssertFalse(text.contains("姓名"))
        XCTAssertFalse(text.contains("工号"))
        XCTAssertTrue(text.contains("备注"))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertEqual(Set(fields.keys), ["id","title","fields","deadline"])
        for preset in DepartmentToolTemplate.allCases where preset != .custom {
            try DepartmentToolForm(template: preset, now: now).validate()
        }
    }

    func testFieldValidationRejectsUndefinedChoiceDuplicateNameAndInvalidDate() throws {
        let field = DepartmentToolField("份数",.number)
        XCTAssertTrue(try field.checked("0") == "0")
        for raw in ["1e3","-1","1.001","NaN","1000000","","01.1"] {
            XCTAssertThrowsError(try field.checked(raw),raw)
        }
        let date = DepartmentToolField("日期",.date)
        XCTAssertEqual(try date.checked("2028-02-29"),"2028-02-29")
        for raw in ["2027-02-29","2028-1-01","2028-02-31","2028-12-32"] {
            XCTAssertThrowsError(try date.checked(raw))
        }
        var form = DepartmentToolForm(template: .leave, now: now)
        let fields = form.fields
        var value = [fields[0].id:"模拟",fields[1].id:"其他",fields[2].id:"2028-02-29",fields[3].id:"2028-02-28",fields[4].id:"1"]
        XCTAssertThrowsError(try form.checked(value))
        value[fields[3].id] = "2028-03-01"
        XCTAssertNoThrow(try form.checked(value))
        value[fields[1].id] = "未列出"
        XCTAssertThrowsError(try form.checked(value))
        value[fields[1].id] = "其他"
        value["admin"] = "1"
        XCTAssertThrowsError(try form.checked(value))
        form.fields.append(DepartmentToolField("姓名"))
        XCTAssertThrowsError(try form.validate())
        form.fields = [DepartmentToolField("选择",.choice,options:["一","一"])]
        XCTAssertThrowsError(try form.validate())
    }

    func testRevisionPreservesSubmittedEntriesAndDecisionHistoryOnRollback() throws {
        let form = DepartmentToolForm(template: .survey, now: now)
        var tool = try DepartmentTool(template: .survey, form: form, now: now)
        try tool.change(form.id) { try $0.enter(values: [form.fields[0].id:"模拟"], at: now) }
        let row = try XCTUnwrap(tool.current.records.first)
        try tool.change(form.id) { try $0.review(row, status: .approved, comment: "核对无误", at: now) }
        XCTAssertThrowsError(try tool.change(form.id) { try $0.review(row, status: .declined, comment:"旧快照") })
        var copy = form.newRevision(now: now)
        copy.title = "更名"
        try tool.revise(copy, replacing: form.id, now: now)
        XCTAssertEqual(tool.versions.first?.state, .closed)
        XCTAssertEqual(tool.versions.first?.approved, 1)
        XCTAssertEqual(tool.current.records.count, 0)
        XCTAssertThrowsError(try tool.change(form.id) { try $0.enter(values:[form.fields[0].id:"重复"], at: now) })
        try tool.revise(form.newRevision(now:now), replacing:copy.id, now:now)
        XCTAssertEqual(tool.current.form.title,form.title)
        XCTAssertNotEqual(tool.current.id,form.id)
        try tool.validate()
        let data = try JSONEncoder().encode(tool)
        XCTAssertEqual(try JSONDecoder().decode(DepartmentTool.self, from:data),tool)
    }

    func testIdempotentSnapshotsRetainReviewsAndRejectMismatchedResponsesAtomically() throws {
        let form = DepartmentToolForm(template: .survey, now: now)
        var version = DepartmentToolRevision(form: form, state: .online)
        let item = DepartmentToolSubmission(values: [form.fields[0].id:"第一条"],createdAt: form.deadline-1)
        let list = DepartmentToolRevision.Snapshot(id:form.id, items:[item], closed:false)
        try version.merge(list,now:now)
        let row = try XCTUnwrap(version.records.first)
        try version.review(row,status:.approved,comment:"",at:now)
        try version.merge(list,now:now)
        XCTAssertEqual(version.approved,1)
        let before = version
        var changed = item
        changed.values[form.fields[0].id] = "篡改"
        for rows in [[],[item,item],[changed]] {
            XCTAssertThrowsError(try version.merge(.init(id:form.id,items:rows,closed:true),now:now))
            XCTAssertEqual(version,before)
        }
        XCTAssertThrowsError(try version.merge(list,closing:true))
        try version.merge(.init(id:form.id,items:[item],closed:true),closing:true)
        XCTAssertEqual(version.state,.closed)
        XCTAssertThrowsError(try version.merge(list))
    }

    func testPublishedVersionsNeedFinalSnapshotUntilRetentionEnds() throws {
        let form = DepartmentToolForm(template: .survey)
        var tool = try DepartmentTool(template: .survey, form: form)
        try tool.change(form.id) { $0.state = .online }
        XCTAssertThrowsError(try tool.change(form.id) { try $0.archive() })
        XCTAssertThrowsError(try tool.revise(form.newRevision(), replacing: form.id))
        var old = form
        old.deadline = Int(Date().timeIntervalSince1970) - 31 * 86400
        var previous = DepartmentToolRevision(form:old, state:.online)
        let item = DepartmentToolSubmission(values:[form.fields[0].id:"保留"],createdAt:old.deadline-1)
        try previous.merge(.init(id:form.id,items:[item],closed:false))
        try previous.archive()
        XCTAssertEqual(previous.state,.closed)
        XCTAssertEqual(previous.records.count,1)
    }

    func testOfflineReceiptValidatedBeforeImportAndCannotOverwrite() throws {
        var form = DepartmentToolForm(template:.survey,now:now)
        form.title = "</script><script>alert(1)</script>"
        let html = String(decoding: try DepartmentToolExchange.offlinePage(form),as:UTF8.self)
        XCTAssertFalse(html.contains(form.title))
        XCTAssertFalse(html.contains("fetch("))
        let receipt = DepartmentToolExchange.Receipt(formID:form.id,id:UUID().uuidString.lowercased(),values:[form.fields[0].id:"示例"])
        let response = try "DT1." + JSONEncoder().encode(receipt).base64EncodedString()
        let decoded = try DepartmentToolExchange.read(response,for:form)
        XCTAssertThrowsError(try DepartmentToolExchange.read(response,for:form.newRevision()))
        XCTAssertThrowsError(try DepartmentToolExchange.read("DT1.%%%",for:form))
        var revision = DepartmentToolRevision(form: form)
        try revision.enter(values:decoded.values,channel:.returned,id:decoded.id,at:now)
        XCTAssertThrowsError(try revision.enter(values:decoded.values,channel:.returned,id:decoded.id,at:now))
        XCTAssertThrowsError(try revision.enter(values:decoded.values,at:form.end))
    }

    func testApprovalOnlyTotalsAndRealExcelKeepNumericIDsAsText() throws {
        var form = DepartmentToolForm(template:.survey,now:now)
        form.fields = [.init("工号"),.init("时长",.number),.init("备注")]
        var version = DepartmentToolRevision(form:form)
        for (i, n) in ["0.1","0.2","4"].enumerated() {
            try version.enter(values:[form.fields[0].id:"001",form.fields[1].id:n,form.fields[2].id:"=SUM(1,2)"],at:now)
            let row = try XCTUnwrap(version.records.first)
            if i != 2 { try version.review(row,status:.approved,comment:"<>&",at:now) }
        }
        XCTAssertEqual(version.totals.last?.value,"0.3")
        let xlsx = DepartmentToolExchange.excel(version)
        XCTAssertTrue(xlsx.starts(with:[80,75,3,4]))
        for value in ["xl/worksheets/sheet3.xml",">001</t>",">=SUM(1,2)</t>","&lt;&gt;&amp;","<v>0.3</v>"] {
            XCTAssertNotNil(xlsx.range(of:Data(value.utf8)),value)
        }
        XCTAssertNil(xlsx.range(of:Data("<f>".utf8)))
    }
}
