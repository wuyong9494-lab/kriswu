import Foundation

/// Anonymous, deterministic summary of one explicitly opened workbook.
/// Never substitute a different file when more than one covers a period.
struct DutyHoursBrief: Sendable {
    enum Step: String, Sendable {
        case confirm = "先核对迁移结果"
        case cache = "仅供核对本机记录"
        case refresh = "先刷新汇总"
        case excess = "先核对超额记录"
        case pending = "提醒未交人员"
        case missing = "已截止，核对缺报"
        case review = "核对异常项"
        case revisions = "核对导出后变化"
        case export = "可导出原表"
        case close = "核对后结束收集"
        case archive = "保存加密归档"
    }

    static func reminderDate(deadline: Date, hours: Int, now: Date = Date()) -> Date? {
        guard [1, 24].contains(hours) else { return nil }
        let fire = deadline.addingTimeInterval(-TimeInterval(hours * 3600))
        return fire.timeIntervalSince(now) >= 60 ? fire : nil
    }

    let step: Step
    let report: String
    let reminder: String?

    init(task: DutyHoursCollection, history: DutyHoursHistory) {
        let missing = task.pending.count
        let reviews = task.exceptions.count
        let updates = task.updatedAfterDelivery.count
        let tooMany = task.overLimitPeople.count
        let synced = task.lastSync != nil && task.status != nil
        if task.awaitingTransfer { step = .confirm }
        else if task.exportKind == .cached { step = .cache }
        else if !synced { step = .refresh }
        else if tooMany > 0 { step = .excess }
        else if missing > 0 { step = task.closed ? .missing : .pending }
        else if reviews > 0 { step = .review }
        else if updates > 0 { step = .revisions }
        else if task.lastDelivery == nil { step = .export }
        else if task.status?.closed == true { step = .archive }
        else { step = task.closed ? .refresh : .close }

        func days(_ value: Int) -> String {
            let n = abs(value)
            let decimal = n % 100 == 0 ? "" : (n % 10 == 0 ? ".\(n % 100 / 10)" : String(format: ".%02d", n % 100))
            return (value < 0 ? "−" : "") + String(n / 100) + decimal
        }
        let confirmed = task.status?.closed == true && task.readyForDelivery && !task.awaitingTransfer
        var lines = [task.title + (confirmed ? " · 已核齐" : " · 进度快照")]
        if synced, let stamp = task.lastSync {
            lines.append("截至 " + stamp.formatted(date: .abbreviated, time: .shortened))
            lines.append("已交 \(task.count)/\(task.participants.count) 人，待交 \(missing) 人，需核对 \(reviews) 人。")
            for (index, month) in task.months.enumerated() {
                let accepted = task.status?.members.filter(\.accepted) ?? []
                guard !accepted.isEmpty else {
                    lines.append(month.key + "　暂无有效提交")
                    continue
                }
                let amount = accepted.reduce(0) { $0 + $1.hundredths(index) }
                var line = month.key + "　已报 " + days(amount) + " 人天"
                if confirmed, let c = DutyHoursHistorySummary.comparison(history, selected: month.key),
                   c.sameRoster, history.tasks(in: month.key).first?.id == task.id,
                   let prior = history.tasks(in: c.previous).first, prior.status?.closed == true,
                   !prior.awaitingTransfer, c.newHundredths == amount {
                    line += c.difference == 0 ? "，与上月持平" :
                        "，较上月" + (c.difference > 0 ? "增加" : "减少") + days(abs(c.difference)) + " 人天"
                }
                lines.append(line)
            }
            lines.append("新项目涉及 \(task.peopleWithNewProjects.count) 人，离职涉及 \(task.departedPeople.count) 人。")
            if tooMany > 0 { lines.append("含 \(tooMany) 人超额，尚不可作为最终汇总。") }
            if updates > 0 { lines.append("上次导出后有 \(updates) 人变化，请重新核对。") }
        } else {
            lines.append("尚未收到汇总，不能推算填报进度。")
        }
        if !confirmed { lines.append("未交不计零，当前数字仅供核对。") }
        if step == .cache || step == .confirm { lines.append(step.rawValue) }
        report = lines.joined(separator: "\n")
        reminder = synced && !task.closed && !task.awaitingTransfer && missing > 0
            ? task.title + "还有 \(missing) 人待交。请在" + task.invitationDeadline + "前通过原链接填写，已交同事无需重复提交。" : nil
    }
}
