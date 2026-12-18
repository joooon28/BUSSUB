import SwiftUI

struct RoutineEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var plans: [RoutineDayPlan]
    @State private var selectedWeekday: Int
    @State private var destinationQuery: String
    let onSave: ([RoutineDayPlan]) -> Void

    init(routine: RecurringRoutine, onSave: @escaping ([RoutineDayPlan]) -> Void) {
        var initialPlans = (1...7).map { weekday in
            routine.days.first(where: { $0.weekday == weekday })
                ?? RoutineDayPlan(weekday: weekday, enabled: false,
                    destinationName: "", arrivalHour: 9, arrivalMinute: 0)
        }
        let selected = initialPlans.first(where: \.enabled)?.weekday
            ?? Calendar.current.component(.weekday, from: .now)
        if !initialPlans.contains(where: \.enabled) { initialPlans[selected - 1].enabled = true }
        _plans = State(initialValue: initialPlans)
        _selectedWeekday = State(initialValue: selected)
        _destinationQuery = State(initialValue: initialPlans[selected - 1].destinationName)
        self.onSave = onSave
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                RoutineSheetHeader(title: "일정 · 목적지 설정", canConfirm: canSave,
                    onCancel: { dismiss() }, onConfirm: {
                        onSave(plans)
                        dismiss()
                    })
                timeWheel
                VStack(spacing: 20) {
                    weekdayCard
                    RoutineSearchCard(label: "목적지", query: $destinationQuery,
                        onQueryChange: {
                            plans[selectedIndex].destinationName = ""
                            plans[selectedIndex].destinationLatitude = nil
                            plans[selectedIndex].destinationLongitude = nil
                        }, onSelect: { choice in
                            plans[selectedIndex].destinationName = choice.name
                            plans[selectedIndex].destinationLatitude = choice.latitude
                            plans[selectedIndex].destinationLongitude = choice.longitude
                            destinationQuery = choice.name
                            for index in plans.indices where plans[index].enabled &&
                                plans[index].destinationName.isEmpty {
                                plans[index].destinationName = choice.name
                                plans[index].destinationLatitude = choice.latitude
                                plans[index].destinationLongitude = choice.longitude
                            }
                        })
                    .id(selectedWeekday)
                }
                .padding(.horizontal, 20)
            }
            .padding(.top, 20)
            .padding(.bottom, 110)
        }
        .background(Color("Neutral700"))
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(40)
        .onChange(of: selectedWeekday) { _, weekday in
            destinationQuery = plans[weekday - 1].destinationName
        }
    }

    private var selectedIndex: Int { selectedWeekday - 1 }

    private var canSave: Bool {
        plans.contains(where: \.enabled) &&
            !plans.contains(where: { $0.enabled && !hasSelectedPlace($0) })
    }

    private var timeWheel: some View {
        HStack(spacing: 0) {
            Picker("오전 오후", selection: periodBinding) {
                Text("오전").tag(0)
                Text("오후").tag(1)
            }
            Picker("시", selection: hourBinding) {
                ForEach(1...12, id: \.self) { Text("\($0)").tag($0) }
            }
            Picker("분", selection: minuteBinding) {
                ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
            }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .frame(height: 261)
        .padding(.horizontal, 36)
    }

    private var weekdayCard: some View {
        VStack(spacing: 14) {
            HStack {
                Text("반복").foregroundStyle(Color("HomeText"))
                Spacer()
                Text(repeatSummary).foregroundStyle(Color("HomeMutedText"))
            }
            .font(.system(size: 16, weight: .medium))
            Rectangle().fill(Color("HomeOutline")).frame(height: 1)
            HStack(spacing: 0) {
                ForEach(1...7, id: \.self) { weekday in
                    Button {
                        selectWeekday(weekday)
                    } label: {
                        Text(shortWeekdayName(weekday))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(plans[weekday - 1].enabled
                                ? Color("Neutral800") : Color("Neutral100"))
                            .frame(width: 36, height: 36)
                            .background(plans[weekday - 1].enabled
                                ? Color("Yellow500") : Color("Neutral600"), in: Circle())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(weekdayName(weekday)) 안내 \(plans[weekday - 1].enabled ? "켜짐" : "꺼짐")")
                    if weekday < 7 { Spacer(minLength: 0) }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(20)
        .background(Color("SheetPanel"))
        .clipShape(RoundedRectangle(cornerRadius: 26))
    }

    private var repeatSummary: String {
        let enabled = Set(plans.filter(\.enabled).map(\.weekday))
        if enabled == Set(2...6) { return "주중" }
        if enabled == Set([1, 7]) { return "주말" }
        let names = plans.filter(\.enabled).map { shortWeekdayName($0.weekday) }
        return names.isEmpty ? "요일 선택" : "\(names.joined(separator: "·"))요일마다"
    }

    private func selectWeekday(_ weekday: Int) {
        let index = weekday - 1
        if weekday == selectedWeekday && plans[index].enabled {
            plans[index].enabled = false
            if let next = plans.first(where: \.enabled) { selectedWeekday = next.weekday }
        } else {
            if !plans[index].enabled {
                plans[index].arrivalHour = plans[selectedIndex].arrivalHour
                plans[index].arrivalMinute = plans[selectedIndex].arrivalMinute
                if plans[index].destinationName.isEmpty {
                    plans[index].destinationName = plans[selectedIndex].destinationName
                    plans[index].destinationLatitude = plans[selectedIndex].destinationLatitude
                    plans[index].destinationLongitude = plans[selectedIndex].destinationLongitude
                }
            }
            plans[index].enabled = true
            selectedWeekday = weekday
        }
    }

    private var periodBinding: Binding<Int> {
        Binding(get: { plans[selectedIndex].arrivalHour >= 12 ? 1 : 0 }, set: { period in
            plans[selectedIndex].arrivalHour = plans[selectedIndex].arrivalHour % 12
                + (period == 1 ? 12 : 0)
        })
    }

    private var hourBinding: Binding<Int> {
        Binding(get: {
            let hour = plans[selectedIndex].arrivalHour % 12
            return hour == 0 ? 12 : hour
        }, set: { hour in
            plans[selectedIndex].arrivalHour = hour % 12
                + (plans[selectedIndex].arrivalHour >= 12 ? 12 : 0)
        })
    }

    private var minuteBinding: Binding<Int> {
        Binding(get: { plans[selectedIndex].arrivalMinute },
                set: { plans[selectedIndex].arrivalMinute = $0 })
    }

    private func hasSelectedPlace(_ plan: RoutineDayPlan) -> Bool {
        plan.destinationName == "서강대 마태오관"
            || plan.destinationName == "서강대 아담샬관"
            || (plan.destinationLatitude != nil && plan.destinationLongitude != nil)
    }

    private func weekdayName(_ weekday: Int) -> String {
        ["", "일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"][weekday]
    }

    private func shortWeekdayName(_ weekday: Int) -> String {
        ["", "일", "월", "화", "수", "목", "금", "토"][weekday]
    }
}
