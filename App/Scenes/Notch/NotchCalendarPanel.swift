import SwiftUI

/// Right half of the full notch skin: month / year, a one-week strip with today highlighted, then the
/// next event or the empty state.
struct NotchCalendarPanel: View {
    @ObservedObject var calendar: CalendarService
    var onExpand: (() -> Void)?

    var body: some View {
        let date = calendar.selectedDate
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: date.formatted(.dateTime.month(.abbreviated))).font(.system(size: 18, weight: .bold, design: .rounded))
                    Text(verbatim: date.formatted(.dateTime.year())).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                if let onExpand {
                    Button(action: onExpand) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 26, height: 20)
                            .background(Capsule().fill(.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Calendar"))
                    .help(Text("Open Details"))
                }
            }
            weekStrip(date)
            if Calendar.current.isDateInToday(date) { dayProgress }
            TimelineView(.periodic(from: .now, by: 15)) { context in
                events(for: date, now: context.date)
                meetingInbox(now: context.date)
            }
            Spacer(minLength: 0)
        }
        .onAppear { calendar.startEvents(requestAccess: false) }
    }

    /// Phase 9.1 — how much of today has gone. Clock arithmetic only, refreshed once a minute while the
    /// card is on screen; the model owns the maths and the accessibility text carries the same numbers.
    private var dayProgress: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let progress = DayProgress.make(now: context.date)
            let remaining = Self.clock(progress.remaining)
            HStack(spacing: 6) {
                Text("Day")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.10))
                        Capsule()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: max(2, geo.size.width * progress.fraction))
                    }
                }
                .frame(width: 54, height: 3)
                Text(verbatim: "\(progress.percent)%")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 0)
                Text(verbatim: "\(remaining) \(String(localized: "left"))")
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Day"))
            .accessibilityValue(Text(verbatim: "\(progress.percent)% · \(remaining) \(String(localized: "left"))"))
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 3600, (total % 3600) / 60)
    }

    /// The active-session inbox under the next-event row. The next event is already drawn above, so this
    /// lists only the rows after it. It is empty when there is one meeting or none.
    @ViewBuilder
    private func meetingInbox(now: Date) -> some View {
        let slots = calendar.events.map {
            MeetingSlot(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay)
        }
        let rows = Array(MeetingTimeline.inbox(slots, now: now).dropFirst().prefix(3))
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(rows) { slot in
                    HStack(spacing: 5) {
                        Circle().fill(slot.start <= now ? Color.green : Color.accentColor)
                            .frame(width: 4, height: 4)
                        Text(verbatim: slot.title).font(.system(size: 10, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(verbatim: slot.start.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func weekStrip(_ now: Date) -> some View {
        HStack(spacing: 0) {
            ForEach(NotchLayoutSpec.weekStrip(now: now), id: \.date) { day in
                VStack(spacing: 2) {
                    Text(verbatim: day.date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    Text(verbatim: "\(day.dayNumber)")
                        .font(.system(size: 12, weight: day.isToday ? .bold : .regular)).monospacedDigit()
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(day.isToday ? Color.accentColor : .clear))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func events(for date: Date, now: Date) -> some View {
        let isToday = Calendar.current.isDate(date, inSameDayAs: now)
        let upcoming = calendar.events.filter { !isToday || $0.isAllDay || $0.end > now }
        if calendar.eventsAccess == .unknown {
            Button("Connect Calendar") { calendar.startEvents() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else if calendar.eventsAccess == .denied {
            Text("Calendar access is off").font(.system(size: 11)).foregroundStyle(.secondary)
        } else if let next = upcoming.first {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(next.color).frame(width: 3, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: next.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if !next.isAllDay {
                        let time = next.start.formatted(date: .omitted, time: .shortened)
                        let countdown = isToday ? EventTimeUntil.resolve(start: next.start, end: next.end, now: now).label : nil
                        Text(verbatim: countdown.map { "\(time) · \($0)" } ?? time)
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: 8) {
                (isToday ? Text("No events today") : Text("No events"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "calendar").font(.system(size: 22)).foregroundStyle(.white.opacity(0.4))
            }
        }
    }
}
