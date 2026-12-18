# BUSSUB iOS 프로토타입

BUSSUB은 캘린더 일정이나 반복 일정의 도착 시각을 교통 경로와 연결해, 언제 출발해야 하는지와 현재 교통편을 놓쳤을 때의 영향을 Live Activity로 보여 주는 iPhone 프로토타입입니다.

## 사용 흐름

1. 장소가 있는 캘린더 일정을 선택하거나 요일별 반복 일정을 등록합니다.
2. 출발 준비 Live Activity에서 경로 확인을 누르면 앱이 현재 위치와 교통 정보를 조회합니다.
3. 앱은 목적지 건물 도착 예상 시각을 일정 시각과 비교해 출발 마감과 도착 여유를 표시합니다.
4. 이동 중에는 앱의 위치 추적 결과로 버스 진행과 하차 접근을 추정하고 Live Activity를 갱신합니다.

조회되지 않은 다음 차의 도착 시각은 예측해 표시하지 않습니다. 실제 이동에서는 버스 구간의 도착 정보와 위치 진행, 하차 안내, 목적지 도착 화면을 확인했습니다. 지하철 역 진행 갱신이 늦었고 잠실역 하차 후 다음 버스 안내로 자동 전환되지 않은 한계가 있습니다.

## 주요 코드

- `BusSubwayApp/ContentView.swift`: 일정 선택과 경로 확인 화면
- `BusSubwayApp/RecurringRoutineService.swift`: 반복 일정과 준비 안내 예약
- `BusSubwayApp/JourneyLocationTracker.swift`: 이동 중 위치 갱신과 단계 판단
- `BusSubwayApp/KakaoTransitService.swift`, `BusSubwayApp/GyeonggiBusService.swift`: 경로와 버스 정보 조회
- `BusSubwayApp/RouteRecommendation.swift`: 탑승 가능성과 도착 여유 판단
- `Shared/`: 앱과 위젯이 공유하는 이동 상태 및 App Intent
- `BusSubwayWidget/JourneyLiveActivity.swift`: Live Activity 화면

## 로컬 빌드

1. Xcode에서 `BUSSUBPrototype.xcodeproj`를 엽니다. `project.yml`을 수정했다면 `xcodegen generate`로 프로젝트를 다시 생성합니다.
2. `.env.example`을 `.env`로 복사하고 본인에게 발급된 API 키를 입력합니다. 최소한 `PUBLIC_DATA_SERVICE_KEY`가 필요하며 카카오, 서울 지하철, 서울 버스 정보는 각 키를 추가해야 조회할 수 있습니다.
3. `python3 prepare_local_secrets.py`를 실행해 `BusSubwayApp/LocalSecrets.swift`를 생성합니다.
4. Xcode에서 본인의 개발 팀을 선택한 뒤 iPhone 대상으로 빌드합니다. 캘린더, 위치, Live Activity 권한이 필요합니다.

`.env`와 생성된 `LocalSecrets.swift`는 Git에서 제외됩니다. API 키 없이 실시간 교통 데이터 조회는 재현할 수 없습니다.
