import ActivityKit
import CoreLocation
import EventKit
import SwiftUI

struct ContentView: View {
    private enum CalendarStep { case initial, choosing, configured }
    private enum RoutineStep: Int { case initial, originNeeded, planNeeded, review, complete }

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("bussub.homeSetupCompleted") private var homeSetupCompleted = false
    @State private var routineStepRaw = RoutineStep.initial.rawValue
    @AppStorage("bussub.routineReset20261208") private var routineResetCompleted = false
    @AppStorage("bussub.calendarArrivalMarginMinutes") private var arrivalMarginMinutes = 10
    @AppStorage("bussub.selectedCalendarEventID") private var savedCalendarEventID = ""
    @State private var calendarEvents: [CalendarEventOption] = []
    @State private var calendarStep: CalendarStep = .initial
    @State private var pendingCalendarEvent: CalendarEventOption?
    @State private var selectedCalendarEvent: CalendarEventOption?
    @State private var calendarPlace: CalendarPlaceCandidate?
    @State private var calendarPlaceQuery: String?
    @State private var calendarMessage: String?
    @State private var isLoadingCalendar = false
    @State private var appliedCalendarEventID: String?
    @AppStorage("bussub.calendarReminderLeadMinutes") private var reminderLeadMinutes = 120
    @State private var scheduledReminderDate: Date?
    @State private var reminderMessage: String?
    @State private var isSchedulingCalendarReminder = false
    @State private var calendarReminderNeedsUpdate = false
    @State private var isReconcilingCalendar = false
    @State private var routine = RecurringRoutine.load()
    @State private var draftRoutine = RecurringRoutine.loadDraft()
    @State private var routineSchedule: RoutineScheduleResult?
    @State private var routineMessage: String?
    @State private var isSchedulingRoutine = false
    @State private var showingRoutineEditor = false
    @State private var showingRoutineEditActions = false
    @State private var showingOriginActions = false
    @State private var showingOriginSearch = false
    @State private var pendingOriginSearch = false
    @State private var isSettingRoutineOrigin = false
    @State private var debugResetHandled = false
    @State private var showingQuickDestinationSearch = false
    @State private var quickDestination: RoutinePlaceChoice?
    @State private var isStartingQuickJourney = false
    @State private var quickJourneyMessage: String?

    private var routineStep: RoutineStep {
        if homeSetupCompleted { return .complete }
        return RoutineStep(rawValue: routineStepRaw) ?? .initial
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    calendarHomeCard
                    routineHomeCard
                    quickJourneyCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 35)
            }
            .background(Color("HomeBackground"))
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: arrivalMarginMinutes) { _, _ in
                if scheduledReminderDate != nil { calendarReminderNeedsUpdate = true }
            }
            .onChange(of: reminderLeadMinutes) { _, _ in
                if scheduledReminderDate != nil { calendarReminderNeedsUpdate = true }
            }
            .onChange(of: draftRoutine.preparationMinutes) { _, _ in draftRoutine.saveDraft() }
            .onChange(of: draftRoutine.marginMinutes) { _, _ in draftRoutine.saveDraft() }
            .onChange(of: routine.preparationMinutes) { _, _ in markRoutineChanged() }
            .onChange(of: routine.marginMinutes) { _, _ in markRoutineChanged() }
            .task {
                #if DEBUG
                if !debugResetHandled && ProcessInfo.processInfo.arguments.contains("--bussub-reset-schedules") {
                    debugResetHandled = true
                    await resetSavedSchedules()
                    return
                }
                #endif
                await resetExistingRoutineOnce()
                if homeSetupCompleted { await reconcileRoutine() }
                await reconcileCalendarReminders()
                await restoreCalendarSelection()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background && !homeSetupCompleted {
                    routineStepRaw = RoutineStep.initial.rawValue
                    draftRoutine = RecurringRoutine.emptyDraft()
                    draftRoutine.saveDraft()
                }
                if phase == .active {
                    JourneyLocationTracker.shared.resumeIfNeeded()
                    Task {
                        if homeSetupCompleted { await reconcileRoutine() }
                        await reconcileCalendarReminders()
                        await restoreCalendarSelection()
                    }
                }
            }
            .sheet(isPresented: $showingRoutineEditor) {
                RoutineEditorView(routine: routineStep == .complete ? routine : draftRoutine) { plans in
                    if routineStep == .complete {
                        routine.days = plans
                        routine.save()
                        routineSchedule = nil
                        Task { await scheduleRoutine(forceReplacePending: true) }
                    } else {
                        draftRoutine.days = plans
                        draftRoutine.saveDraft()
                        routineStepRaw = RoutineStep.review.rawValue
                    }
                }
            }
            .sheet(isPresented: $showingOriginSearch) {
                RoutinePlaceSearchView(query: "", title: "고정 출발지 설정") { choice in
                    if routineStep == .complete {
                        routine.originName = choice.name
                        routine.originLatitude = choice.latitude
                        routine.originLongitude = choice.longitude
                        markRoutineChanged()
                    } else {
                        draftRoutine.originName = choice.name
                        draftRoutine.originLatitude = choice.latitude
                        draftRoutine.originLongitude = choice.longitude
                        draftRoutine.saveDraft()
                        routineMessage = nil
                        routineStepRaw = draftRoutine.days.contains(where: \.enabled)
                            ? RoutineStep.review.rawValue : RoutineStep.planNeeded.rawValue
                    }
                }
            }
            .sheet(isPresented: $showingQuickDestinationSearch) {
                RoutinePlaceSearchView(query: "", title: "목적지 선택", searchLabel: "목적지") { choice in
                    quickDestination = choice
                    quickJourneyMessage = nil
                }
            }
            .confirmationDialog("고정 출발지", isPresented: $showingOriginActions) {
                Button("현재 위치를 출발지로 저장") {
                    Task {
                        if routineStep == .complete {
                            await setRoutineOrigin()
                        } else {
                            await setDraftRoutineOrigin()
                        }
                    }
                }
                Button("장소 검색해서 설정") { pendingOriginSearch = true }
            } message: {
                Text("저장하면 다음 안내의 출발지를 다시 계산합니다.")
            }
            .onChange(of: showingOriginActions) { _, isPresented in
                guard !isPresented, pendingOriginSearch else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard pendingOriginSearch else { return }
                    pendingOriginSearch = false
                    showingOriginSearch = true
                }
            }
            .confirmationDialog("반복 일정 편집", isPresented: $showingRoutineEditActions) {
                Button("고정 출발지 변경") { showingOriginActions = true }
                Button("일정 · 목적지 편집") { showingRoutineEditor = true }
            }
        }
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .preferredColorScheme(.dark)
    }

    private var calendarHomeCard: some View {
        homeCard {
            if calendarStep == .initial || calendarEvents.isEmpty {
                homePrimaryButton(isLoadingCalendar ? "일정 불러오는 중…" : "다가오는 일정 불러오기") {
                    Task { await loadCalendarEvents() }
                }
                .disabled(isLoadingCalendar)
                Text(calendarMessage ?? "연동된 캘린더에서 일정을 불러오세요.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color("HomeMutedText"))
                    .frame(maxWidth: .infinity)
            } else if calendarStep == .choosing {
                homePrimaryButton("완료") {
                    guard let event = pendingCalendarEvent else { return }
                    Task {
                        await selectCalendarEvent(event)
                        calendarStep = .configured
                    }
                }
                .disabled(pendingCalendarEvent == nil)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(calendarEvents) { event in
                        Button {
                            pendingCalendarEvent = event
                        } label: {
                            calendarEventTile(event, selected: pendingCalendarEvent?.id == event.id)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                if let event = selectedCalendarEvent {
                    if !PreliminaryReminderService().canRestore(event: event) &&
                        (scheduledReminderDate == nil || calendarReminderNeedsUpdate) {
                        homePrimaryButton(isSchedulingCalendarReminder ? "예약 중…" :
                            (calendarReminderNeedsUpdate ? "일정 알림 다시 예약" : "일정 알림 예약")) {
                            Task { await scheduleReminder(for: event) }
                        }
                        .disabled(appliedCalendarEventID != event.id || isSchedulingCalendarReminder)
                    }
                    calendarConfiguredTile(event)
                    Image("HomeDivider").resizable().frame(height: 1)
                    routineStepRow(kind: .preparation, value: $reminderLeadMinutes,
                                   range: 30...240, step: 30)
                    homeStepRow("도착 여유", value: $arrivalMarginMinutes,
                                range: 0...30, step: 5, suffix: "분")
                    HStack {
                        if PreliminaryReminderService().canRestore(event: event) {
                            Button {
                                Task { await restoreReminder(for: event) }
                            } label: {
                                Text(isSchedulingCalendarReminder ? "표시 중…" : "경로 안내")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color("Neutral800"))
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(Color("Yellow500"), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSchedulingCalendarReminder)
                        }
                        Spacer()
                        Button("일정 다시 불러오기") {
                            calendarStep = .choosing
                            pendingCalendarEvent = selectedCalendarEvent
                            Task { await loadCalendarEvents() }
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color("Yellow500"))
                        .disabled(isLoadingCalendar)
                        .contextMenu {
                            if scheduledReminderDate != nil {
                                Button("예약 취소", role: .destructive) {
                                    Task {
                                        await PreliminaryReminderService().cancel(event: event)
                                        scheduledReminderDate = nil
                                        calendarReminderNeedsUpdate = false
                                        reminderMessage = "예약을 취소했습니다."
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 10)
                }
                if let calendarMessage { homeMessage(calendarMessage) }
                if let reminderMessage { homeMessage(reminderMessage) }
            }
        }
    }

    private var quickJourneyCard: some View {
        homeCard {
            homeSectionTitle("경로 바로 테스트", actionTitle: "목적지 선택") {
                showingQuickDestinationSearch = true
            }
            if let quickDestination {
                homeField(quickDestination.name)
            } else {
                Text("목적지를 선택하세요.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color("HomeMutedText"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            homePrimaryButton(isStartingQuickJourney ? "경로 검색 중…" : "현재 위치에서 경로 검색") {
                Task { await startQuickJourney() }
            }
            .disabled(quickDestination == nil || isStartingQuickJourney)
            if let quickJourneyMessage { homeMessage(quickJourneyMessage) }
        }
    }

    private func startQuickJourney() async {
        guard let quickDestination else { return }
        isStartingQuickJourney = true
        defer { isStartingQuickJourney = false }
        quickJourneyMessage = nil
        do {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                throw PreliminaryReminderError.liveActivitiesDisabled
            }
            let location = try await CurrentLocationProbe().fetch()
            let destination = CLLocationCoordinate2D(latitude: quickDestination.latitude,
                                                       longitude: quickDestination.longitude)
            let routes = try await KakaoTransitService().routes(from: location.coordinate, to: destination)
            guard let fastest = routes.map(\.totalTime).min() else {
                throw PreliminaryReminderError.noRoutes
            }
            let target = Date.now.addingTimeInterval(TimeInterval(fastest + 600))
            guard let recommended = await RouteRecommendationService().compare(
                routes, origin: location.coordinate, arrivalTarget: target, marginMinutes: 10
            ).first else { throw PreliminaryReminderError.noRoutes }

            let attributes = JourneyActivityAttributes(destinationName: quickDestination.name,
                destinationLatitude: destination.latitude, destinationLongitude: destination.longitude,
                arrivalTarget: target, marginMinutes: 10)
            var state = JourneyActivityAttributes.ContentState(
                summary: recommended.summary, expectedArrival: recommended.expectedArrival,
                latestDeparture: recommended.latestDeparture, meetsTarget: recommended.meetsTarget,
                firstTransportConfirmed: recommended.boardingRank == 0,
                kakaoRank: recommended.kakaoRank, selectedSeats: recommended.selectedSeats,
                reason: recommended.reason, shortReason: recommended.shortReason,
                alternative: nil, checkedAt: recommended.checkedAt,
                locationCheckedAt: location.timestamp,
                locationAccuracyMeters: Int(location.horizontalAccuracy.rounded()),
                departureGuidance: recommended.actionGuidance())
            state.subwayJourney = recommended.route.subwayJourney
            state.line5Journey = recommended.route.line5Journey
            state.hasBusThenSubway = recommended.route.firstBus != nil && recommended.route.subwayJourney != nil
            state.busJourney = recommended.route.busJourney
            state.busArrivals = recommended.busArrivals
            state.routeDisplay = recommended.route.routeDisplay
            state.selectedRouteKind = recommended.route.routeKind

            let activity = try Activity<JourneyActivityAttributes>.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: .now.addingTimeInterval(300)),
                pushType: nil)
            JourneyLocationTracker.shared.resumeIfNeeded()
            if let subway = SubwayArrivalUpdate.firstBoardingJourney(state) {
                await SubwayArrivalUpdate.refresh(activity, journey: subway)
            }
            for old in Activity<JourneyActivityAttributes>.activities where
                old.id != activity.id && old.attributes.calendarEventID == nil &&
                old.attributes.routineOccurrenceID == nil {
                await old.end(nil, dismissalPolicy: .immediate)
            }
            quickJourneyMessage = "경로를 표시했습니다. 잠금화면에서 확인하세요."
        } catch {
            quickJourneyMessage = "경로 검색 실패 · \(error.localizedDescription)"
        }
    }

    private func calendarEventTile(_ event: CalendarEventOption, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(event.title).font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(selected ? Color("Yellow500") : Color("HomeText"))
            Text(koreanEventDate(event.startDate))
                .font(.system(size: 12)).foregroundStyle(Color("HomeSecondaryText"))
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(event.placeDescription).font(.system(size: 12))
                .foregroundStyle(Color("HomeSecondaryText"))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .frame(minHeight: 84, alignment: .topLeading)
        .background(selected ? Color("HomeSelection") : Color("HomeField"))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(selected ? Color("HomeSelectionBorder") : Color("HomeOutline"), lineWidth: 1))
    }

    private func calendarConfiguredTile(_ event: CalendarEventOption) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(koreanEventDate(event.startDate))
                    .foregroundStyle(Color("HomeSecondaryText"))
                Spacer(minLength: 4)
                Text(calendarCountdown(event.startDate))
                    .foregroundStyle(Color("HomeMutedText"))
            }
            .font(.system(size: 12, weight: .medium))
            HStack(spacing: 8) {
                Text(event.title).lineLimit(1)
                Spacer(minLength: 4)
                Text(event.location.isEmpty ? (event.titleDetails.place ?? "장소 없음") : event.location)
                    .lineLimit(1)
                    .multilineTextAlignment(.trailing)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color("HomeText"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color("HomeField"))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(Color("HomeOutline"), lineWidth: 1))
    }

    private func calendarCountdown(_ date: Date) -> String {
        let days = Calendar.current.dateComponents([.day],
            from: Calendar.current.startOfDay(for: .now),
            to: Calendar.current.startOfDay(for: date)).day ?? 0
        return days <= 0 ? "D-day" : "D-\(days)"
    }

    private func koreanEventDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일 EEEE · HH:mm"
        return formatter.string(from: date)
    }

    private var routineHomeCard: some View {
        homeCard {
            switch routineStep {
            case .initial:
                homePrimaryButton("반복 일정 등록하기") {
                    draftRoutine = RecurringRoutine.emptyDraft()
                    draftRoutine.saveDraft()
                    routineMessage = nil
                    routineStepRaw = RoutineStep.originNeeded.rawValue
                }
                Text("반복되는 일정을 등록해보세요.")
                    .font(.system(size: 14)).foregroundStyle(Color("HomeMutedText"))
                    .frame(maxWidth: .infinity)
            case .originNeeded:
                homePrimaryButton(isSettingRoutineOrigin ? "위치 확인 중…" : "고정 출발지 설정하기") {
                    showingOriginActions = true
                }
                .disabled(isSettingRoutineOrigin)
                homePrimaryButton("일정·목적지 설정하기") { }
                    .disabled(true)
            case .planNeeded:
                homeSectionTitle("고정 출발지", actionTitle: "편집") {
                    showingOriginActions = true
                }
                homeField(draftRoutine.originName ?? "현재 위치로 설정됨")
                homePrimaryButton("일정·목적지 설정하기") {
                    showingRoutineEditor = true
                }
            case .review:
                homePrimaryButton(isSchedulingRoutine ? "예약 중…" : "반복 일정 알림 예약") {
                    Task { await completeRoutineSetup() }
                }
                .disabled(isSchedulingRoutine)
                routineDetails(for: draftRoutine, isComplete: false)
            case .complete:
                if routineSchedule == nil {
                    homePrimaryButton(isSchedulingRoutine ? "예약 중…" : "반복 일정 알림 예약") {
                        Task { await scheduleRoutine() }
                    }
                    .disabled(isSchedulingRoutine)
                }
                routineDetails(for: routine, isComplete: true)
            }
            if let routineMessage { homeMessage(routineMessage) }
        }
    }

    private func routineDetails(for selectedRoutine: RecurringRoutine,
                                isComplete: Bool) -> some View {
        let enabledDays = selectedRoutine.days.filter(\.enabled)
            .sorted { $0.weekday < $1.weekday }
            .reduce(into: [RoutineDayPlan]()) { groups, day in
                if !groups.contains(where: {
                    $0.arrivalHour == day.arrivalHour &&
                    $0.arrivalMinute == day.arrivalMinute &&
                    $0.destinationName == day.destinationName
                }) {
                    groups.append(day)
                }
            }
        return VStack(spacing: 20) {
            VStack(spacing: 14) {
                if !isComplete {
                    routineSectionTitle("고정 출발지") {
                        showingOriginActions = true
                    }
                }
                homeField(selectedRoutine.originName ??
                    (selectedRoutine.originLatitude == nil ? "기본 집 위치" : "현재 위치로 설정됨"),
                    fontSize: 16)
            }
            if isComplete {
                Image("HomeDivider").resizable().frame(height: 1)
            }
            VStack(spacing: 14) {
                if !isComplete {
                    routineSectionTitle("일정 · 목적지") {
                        showingRoutineEditor = true
                    }
                }
                VStack(spacing: 10) {
                ForEach(enabledDays, id: \.weekday) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(weekdayGroupName(for: day, in: selectedRoutine))
                            Spacer(minLength: 8)
                            Text(String(format: "%02d:%02d", day.arrivalHour, day.arrivalMinute))
                                .fixedSize()
                        }
                        Text(day.destinationName).lineLimit(1)
                    }
                    .font(.system(size: 16, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color("HomeField"))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .stroke(Color("HomeOutline"), lineWidth: 1))
                }
                }
            }
            Image("HomeDivider").resizable().frame(height: 1)
            VStack(spacing: 16) {
                routineStepRow(kind: .preparation, value: isComplete
                    ? $routine.preparationMinutes : $draftRoutine.preparationMinutes,
                    range: 10...60, step: 5)
                routineStepRow(kind: .margin, value: isComplete
                    ? $routine.marginMinutes : $draftRoutine.marginMinutes,
                    range: 0...30, step: 5)
            }
            if isComplete {
                Button("반복 일정 편집하기") { showingRoutineEditActions = true }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color("Yellow500"))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 10)
                    .contextMenu {
                        Button("예약 취소", role: .destructive) {
                            Task {
                                do {
                                    try await RecurringRoutineService().cancel()
                                    routineSchedule = nil
                                    routineMessage = "예약된 반복 안내를 취소했습니다."
                                } catch {
                                    routineMessage = "취소 실패: \(error.localizedDescription)"
                                }
                            }
                        }
                    }
            }
        }
    }

    private func routineSectionTitle(_ title: String,
                                     action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).foregroundStyle(Color("HomeMutedText"))
            Spacer()
            Button("편집", action: action)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color("Yellow500"))
        }
        .font(.system(size: 16, weight: .medium))
        .padding(.horizontal, 10)
    }

    private func homeCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 20, content: content)
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(Color("HomeCard"))
            .clipShape(RoundedRectangle(cornerRadius: 26))
    }

    private func homePrimaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color("HomeButtonText"))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
        }
        .buttonStyle(HomePrimaryButtonStyle())
    }

    private func homeSectionTitle(_ title: String, actionTitle: String,
                                  action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).foregroundStyle(Color("HomeText"))
            Spacer()
            Button(actionTitle, action: action)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color("Yellow500"))
        }
        .font(.system(size: 16, weight: .medium))
        .padding(.horizontal, 10)
    }

    private func homeField(_ value: String, fontSize: CGFloat = 16) -> some View {
        Text(value)
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(Color("HomeSecondaryText"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color("HomeField"))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .stroke(Color("HomeOutline"), lineWidth: 1))
    }

    private func homeMessage(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 13))
            .foregroundStyle(Color("HomeMutedText"))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private func homeStepRow(_ title: String, value: Binding<Int>,
                             range: ClosedRange<Int>, step: Int, suffix: String) -> some View {
        HStack(spacing: 0) {
            Text(title).foregroundStyle(Color("HomeText"))
            Text(" \(value.wrappedValue)\(suffix)").foregroundStyle(Color("Blue400"))
            Spacer(minLength: 6)
            homeStepControl(value: value, range: range, step: step)
        }
        .font(.system(size: 16, weight: .medium))
    }

    private enum RoutineStepKind { case preparation, margin }

    private func routineStepRow(kind: RoutineStepKind, value: Binding<Int>,
                                range: ClosedRange<Int>, step: Int) -> some View {
        HStack(spacing: 0) {
            if kind == .preparation {
                Text("권장 출발 ").foregroundStyle(Color("HomeText"))
                Text("\(value.wrappedValue)분 전").foregroundStyle(Color("Blue400"))
                Text(" 알림").foregroundStyle(Color("HomeText"))
            } else {
                Text("도착 여유 ").foregroundStyle(Color("HomeText"))
                Text("\(value.wrappedValue)분").foregroundStyle(Color("Blue400"))
            }
            Spacer(minLength: 6)
            homeStepControl(value: value, range: range, step: step)
        }
        .font(.system(size: 16, weight: .medium))
    }

    private func homeStepControl(value: Binding<Int>, range: ClosedRange<Int>,
                                 step: Int) -> some View {
        HStack(spacing: 0) {
                Button {
                    value.wrappedValue = max(range.lowerBound, value.wrappedValue - step)
                } label: {
                    Image("HomeMinus").renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Color("Neutral100"))
                        .frame(width: 15, height: 15)
                        .frame(width: 44, height: 44)
                }
                .disabled(value.wrappedValue <= range.lowerBound)
                Rectangle().fill(Color("HomeCard")).frame(width: 1, height: 20)
                Button {
                    value.wrappedValue = min(range.upperBound, value.wrappedValue + step)
                } label: {
                    Image("HomePlus").renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Color("Neutral100"))
                        .frame(width: 15, height: 15)
                        .frame(width: 44, height: 44)
                }
                .disabled(value.wrappedValue >= range.upperBound)
        }
        .buttonStyle(.plain)
        .background(Color("Neutral600"))
        .clipShape(Capsule())
    }

    private func weekdayGroupName(for day: RoutineDayPlan, in selectedRoutine: RecurringRoutine) -> String {
        let peers = selectedRoutine.days.filter {
            $0.enabled && $0.arrivalHour == day.arrivalHour &&
            $0.arrivalMinute == day.arrivalMinute && $0.destinationName == day.destinationName
        }
        let names = ["", "일", "월", "화", "수", "목", "금", "토"]
        return peers.sorted { $0.weekday < $1.weekday }
            .map { names[$0.weekday] }.joined(separator: " · ")
    }

    @MainActor
    private func setDraftRoutineOrigin() async {
        guard !isSettingRoutineOrigin else { return }
        isSettingRoutineOrigin = true
        defer { isSettingRoutineOrigin = false }
        do {
            let location = try await CurrentLocationProbe().fetch()
            draftRoutine.originLatitude = location.coordinate.latitude
            draftRoutine.originLongitude = location.coordinate.longitude
            draftRoutine.originName = "현재 위치"
            draftRoutine.saveDraft()
            routineMessage = nil
            if draftRoutine.days.contains(where: \.enabled) {
                routineStepRaw = RoutineStep.review.rawValue
            } else {
                routineStepRaw = RoutineStep.planNeeded.rawValue
            }
        } catch {
            routineMessage = "현재 위치를 확인하지 못했습니다. 장소를 검색해 출발지를 설정할 수 있습니다."
        }
    }

    @MainActor
    private func completeRoutineSetup() async {
        guard draftRoutine.originLatitude != nil,
              draftRoutine.originLongitude != nil,
              draftRoutine.days.contains(where: \.enabled) else {
            routineMessage = "출발지와 일정을 먼저 설정해 주세요."
            return
        }
        guard !isSchedulingRoutine else { return }
        isSchedulingRoutine = true
        defer { isSchedulingRoutine = false }
        do {
            let schedule = try await RecurringRoutineService().schedule(draftRoutine,
                forceReplacePending: true)
            routine = draftRoutine
            routineSchedule = schedule
            routineMessage = nil
            homeSetupCompleted = true
            routineStepRaw = RoutineStep.complete.rawValue
        } catch {
            routineMessage = "반복 안내 예약 실패: \(error.localizedDescription)"
        }
    }

    private func markRoutineChanged() {
        guard homeSetupCompleted else { return }
        routine.save()
        routineSchedule = nil
        routineMessage = "변경한 안내를 다시 예약해 주세요."
    }

    @MainActor
    private func resetExistingRoutineOnce() async {
        guard !routineResetCompleted else { return }
        try? await RecurringRoutineService().cancel()
        UserDefaults.standard.removeObject(forKey: RecurringRoutine.storageKey)
        UserDefaults.standard.removeObject(forKey: RecurringRoutine.draftKey)
        UserDefaults.standard.set(false, forKey: RecurringRoutine.enabledKey)
        routine = RecurringRoutine.load()
        draftRoutine = RecurringRoutine.loadDraft()
        routineSchedule = nil
        routineMessage = nil
        routineStepRaw = RoutineStep.initial.rawValue
        homeSetupCompleted = false
        routineResetCompleted = true
    }

    @MainActor
    private func resetSavedSchedules() async {
        try? await RecurringRoutineService().cancel()
        await PreliminaryReminderService().cancelAll()
        UserDefaults.standard.removeObject(forKey: RecurringRoutine.storageKey)
        UserDefaults.standard.removeObject(forKey: RecurringRoutine.draftKey)
        UserDefaults.standard.set(false, forKey: RecurringRoutine.enabledKey)
        savedCalendarEventID = ""
        arrivalMarginMinutes = 10
        reminderLeadMinutes = 120
        routine = RecurringRoutine.load()
        draftRoutine = RecurringRoutine.loadDraft()
        routineSchedule = nil
        routineMessage = nil
        routineStepRaw = RoutineStep.initial.rawValue
        homeSetupCompleted = false
        selectedCalendarEvent = nil
        pendingCalendarEvent = nil
        calendarPlace = nil
        calendarPlaceQuery = nil
        appliedCalendarEventID = nil
        scheduledReminderDate = nil
        reminderMessage = nil
        calendarReminderNeedsUpdate = false
        calendarEvents = []
        calendarStep = .initial
        routineResetCompleted = true
        print("BUSSUB saved routine and calendar schedule reset complete")
    }

    @MainActor
    private func setRoutineOrigin() async {
        guard !isSettingRoutineOrigin else { return }
        isSettingRoutineOrigin = true
        defer { isSettingRoutineOrigin = false }
        do {
            let location = try await CurrentLocationProbe().fetch()
            routine.originLatitude = location.coordinate.latitude
            routine.originLongitude = location.coordinate.longitude
            routine.save()
            routineMessage = "고정 출발지를 저장했습니다. 다음 3회 안내를 다시 예약합니다."
            await scheduleRoutine(forceReplacePending: true)
        } catch {
            routineMessage = "출발지 저장 실패: 위치 권한과 현재 위치를 확인해 주세요."
        }
    }

    @MainActor
    private func reconcileRoutine() async {
        let service = RecurringRoutineService()
        routineSchedule = service.currentSchedule()
        if service.needsReschedule() {
            await scheduleRoutine()
            return
        }
        if service.shouldReplenish(), !isSchedulingRoutine {
            isSchedulingRoutine = true
            defer { isSchedulingRoutine = false }
            do {
                routineSchedule = try await service.replenish()
                routineMessage = nil
            } catch {
                routineMessage = "반복 안내 보충 실패: \(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func scheduleRoutine(forceReplacePending: Bool = false) async {
        guard !isSchedulingRoutine else { return }
        isSchedulingRoutine = true
        defer { isSchedulingRoutine = false }
        do {
            routineSchedule = try await RecurringRoutineService().schedule(routine,
                forceReplacePending: forceReplacePending)
            routineMessage = nil
        } catch {
            routineSchedule = RecurringRoutineService().currentSchedule()
            routineMessage = "반복 안내 예약 실패: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func loadCalendarEvents() async {
        isLoadingCalendar = true
        defer { isLoadingCalendar = false }
        do {
            await reconcileCalendarReminders()
            calendarEvents = try await CalendarEventService().upcomingEvents()
            calendarMessage = calendarEvents.isEmpty
                ? "앞으로 14일 동안 시간이 지정되고 장소가 입력된 일정이 없습니다." : nil
            if !calendarEvents.isEmpty { calendarStep = .choosing }
        } catch {
            calendarMessage = error.localizedDescription
        }
    }

    @MainActor
    private func selectCalendarEvent(_ event: CalendarEventOption) async {
        if selectedCalendarEvent?.id != event.id { appliedCalendarEventID = nil }
        selectedCalendarEvent = event
        savedCalendarEventID = event.id
        calendarPlace = nil
        scheduledReminderDate = PreliminaryReminderService().scheduledDate(for: event)
        calendarReminderNeedsUpdate = false
        reminderMessage = nil
        await searchCalendarPlace(for: event)
    }

    @MainActor
    private func scheduleReminder(for event: CalendarEventOption) async {
        guard !isSchedulingCalendarReminder,
              appliedCalendarEventID == event.id, let calendarPlace,
              let calendarPlaceQuery else { return }
        isSchedulingCalendarReminder = true
        defer { isSchedulingCalendarReminder = false }
        do {
            scheduledReminderDate = try await PreliminaryReminderService().schedule(
                event: event, place: calendarPlace, selectedPlaceQuery: calendarPlaceQuery,
                minutesBefore: reminderLeadMinutes,
                marginMinutes: arrivalMarginMinutes
            )
            calendarReminderNeedsUpdate = false
            reminderMessage = nil
        } catch {
            reminderMessage = error.localizedDescription
        }
    }

    @MainActor
    private func restoreReminder(for event: CalendarEventOption) async {
        guard !isSchedulingCalendarReminder else { return }
        isSchedulingCalendarReminder = true
        defer { isSchedulingCalendarReminder = false }
        do {
            try await PreliminaryReminderService().restore(event: event)
            scheduledReminderDate = PreliminaryReminderService().scheduledDate(for: event)
            reminderMessage = "잠금화면 안내를 다시 표시했습니다. 현재 위치 확인을 눌러 경로를 새로 확인하세요."
        } catch {
            reminderMessage = "잠금화면 안내 표시 실패: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func searchCalendarPlace(for event: CalendarEventOption) async {
        calendarPlace = nil
        calendarPlaceQuery = nil
        appliedCalendarEventID = nil
        calendarMessage = "일정 장소를 검색 중…"
        guard !event.placeQueries.isEmpty else {
            calendarMessage = CalendarEventError.noLocation.localizedDescription
            return
        }
        for query in event.placeQueries {
            if let place = try? await CalendarEventService().findPlace(query: query) {
                guard selectedCalendarEvent?.id == event.id else { return }
                calendarPlace = place
                calendarPlaceQuery = query
                appliedCalendarEventID = event.id
                calendarMessage = nil
                return
            }
        }
        calendarMessage = CalendarEventError.placeNotFound.localizedDescription
    }

    @MainActor
    private func reconcileCalendarReminders() async {
        guard !isReconcilingCalendar else { return }
        isReconcilingCalendar = true
        defer { isReconcilingCalendar = false }
        do {
            let result = try await PreliminaryReminderService().synchronize()
            guard let message = result.message else { return }
            reminderMessage = message
            selectedCalendarEvent = nil
            calendarPlace = nil
            calendarPlaceQuery = nil
            appliedCalendarEventID = nil
            scheduledReminderDate = nil
            calendarReminderNeedsUpdate = false
            calendarEvents = try await CalendarEventService().upcomingEvents()
        } catch {
            reminderMessage = "캘린더 안내 동기화 실패: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func restoreCalendarSelection() async {
        let eventID = savedCalendarEventID.isEmpty
            ? (PreliminaryReminderService().mostRecentlyScheduledEventID ?? "")
            : savedCalendarEventID
        guard !eventID.isEmpty else { return }
        do {
            let events = try await CalendarEventService().upcomingEvents()
            guard let event = events.first(where: { $0.id == eventID }) else {
                if savedCalendarEventID == eventID { savedCalendarEventID = "" }
                selectedCalendarEvent = nil
                pendingCalendarEvent = nil
                appliedCalendarEventID = nil
                scheduledReminderDate = nil
                calendarEvents = events
                calendarStep = events.isEmpty ? .initial : .choosing
                return
            }
            calendarEvents = events
            pendingCalendarEvent = event
            selectedCalendarEvent = event
            savedCalendarEventID = event.id
            if let settings = PreliminaryReminderService().savedSettings(for: event.id) {
                reminderLeadMinutes = settings.minutesBefore
                arrivalMarginMinutes = settings.marginMinutes
            }
            scheduledReminderDate = PreliminaryReminderService().scheduledDate(for: event)
            calendarReminderNeedsUpdate = false
            calendarStep = .configured
            if let savedPlace = PreliminaryReminderService().savedPlace(for: event.id) {
                calendarPlace = savedPlace.place
                calendarPlaceQuery = savedPlace.query
                appliedCalendarEventID = event.id
                calendarMessage = nil
            } else if appliedCalendarEventID != event.id {
                await searchCalendarPlace(for: event)
            }
        } catch {
            calendarMessage = "선택한 캘린더 일정을 다시 불러오지 못했습니다."
        }
    }

}

private struct HomePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isEnabled ? Color("Yellow500") : Color("HomeDisabledButton"))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

#Preview { ContentView() }
