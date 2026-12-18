import SwiftUI

struct RoutinePlaceChoice: Equatable {
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
}

struct RoutinePlaceSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var chosenPlace: RoutinePlaceChoice?
    let title: String
    let searchLabel: String
    let onSelect: (RoutinePlaceChoice) -> Void

    init(query: String, title: String = "고정 출발지 설정", searchLabel: String = "출발지",
         onSelect: @escaping (RoutinePlaceChoice) -> Void) {
        _query = State(initialValue: query)
        self.title = title
        self.searchLabel = searchLabel
        self.onSelect = onSelect
    }

    var body: some View {
        VStack(spacing: 20) {
            RoutineSheetHeader(title: title, canConfirm: chosenPlace != nil,
                onCancel: { dismiss() }, onConfirm: {
                    guard let chosenPlace else { return }
                    onSelect(chosenPlace)
                    dismiss()
                })
            RoutineSearchCard(label: searchLabel, query: $query,
                onQueryChange: { chosenPlace = nil }, onSelect: { chosenPlace = $0 })
                .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color("Neutral700"))
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(40)
    }
}

struct RoutineSheetHeader: View {
    let title: String
    let canConfirm: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(Color("Neutral100"))
                    .frame(width: 48, height: 48)
                    .background(Color("Neutral600"), in: Circle())
                    .shadow(color: .black.opacity(0.12), radius: 10)
            }
            .accessibilityLabel("닫기")
            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color("HomeText"))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: onConfirm) {
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Color("Neutral800"))
                    .frame(width: 48, height: 48)
                    .background(Color("Yellow500"), in: Circle())
                    .shadow(color: .black.opacity(0.12), radius: 10)
            }
            .disabled(!canConfirm)
            .opacity(canConfirm ? 1 : 0.45)
            .accessibilityLabel("완료")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }
}

struct RoutineSearchCard: View {
    let label: String
    @Binding var query: String
    var onQueryChange: () -> Void = {}
    let onSelect: (RoutinePlaceChoice) -> Void
    @State private var results: [CalendarPlaceCandidate] = []
    @State private var selectedIndex: Int?
    @State private var isSearching = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                TextField(label, text: queryInput,
                    prompt: Text("\(label)를 입력하세요").foregroundColor(Color("HomeMutedText")))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color("HomeText"))
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                Button(isSearching ? "검색 중…" : "검색하기") {
                    Task { await search() }
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color("Yellow500"))
                .frame(minWidth: 76, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(isSearching)
            }
            if !results.isEmpty {
                Rectangle().fill(Color("HomeOutline")).frame(height: 1)
                ForEach(results.indices, id: \.self) { index in
                    let result = results[index]
                    Button {
                        selectedIndex = index
                        onSelect(.init(name: result.name, address: result.address,
                            latitude: result.coordinate.latitude,
                            longitude: result.coordinate.longitude))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(result.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color("Yellow500"))
                                Spacer()
                                if selectedIndex == index {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color("Yellow500"))
                                }
                            }
                            Text(result.address)
                                .font(.system(size: 12))
                                .foregroundStyle(Color("HomeDisabledButton"))
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }
                    .buttonStyle(.plain)
                    if index < results.count - 1 {
                        Rectangle().fill(Color("HomeOutline")).frame(height: 1)
                    }
                }
            }
            if let message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Color("HomeMutedText"))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color("SheetPanel"))
        .clipShape(RoundedRectangle(cornerRadius: 26))
    }

    private var queryInput: Binding<String> {
        Binding(get: { query }, set: { newValue in
            query = newValue
            results = []
            selectedIndex = nil
            message = nil
            onQueryChange()
        })
    }

    @MainActor
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSearching else { return }
        guard !text.isEmpty else {
            message = "검색할 장소 이름이나 주소를 입력해 주세요."
            return
        }
        isSearching = true
        results = []
        selectedIndex = nil
        message = nil
        onQueryChange()
        defer { isSearching = false }
        do {
            let found = try await CalendarEventService().findPlaces(query: text)
            if query.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                results = found
            }
        } catch {
            message = "장소를 찾지 못했습니다. 이름이나 주소를 더 구체적으로 입력해 주세요."
        }
    }
}
