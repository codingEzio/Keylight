# Keylight

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

macOS 앱과 로컬 명령을 빠르게 실행합니다.
축약어로 검색하고, 이 Mac에서 열었던 앱에 따라 검색 결과 순서를 조정합니다.

`add`로 프로젝트를 선택하고 대기 중인 요청을 만들거나 내용을 추가하세요. 기존 요청을 선택하고 ⌘Return으로 전송합니다. `proj`는 일회성 요청을 만들고 바로 전송합니다. 전송한 파일은 유지되며 대기 중인 요청은 다음에도 표시됩니다. 설정의 Requests에서 범위, 고정 순서, 저장 위치와 사전 설정을 변경할 수 있습니다. 기본값은 `gpt-6.1-terra`, `high`, `Development`입니다.

선택 사항인 요청 기능은 로컬 프로젝트 디렉터리를 사용합니다. 전송에는 호환되는 로그인된 ChatGPT 데스크톱 앱이 필요합니다. 설정에서 활성화하면 `clip`은 로컬 텍스트 및 이미지 검색 기록을, `emp`는 마우스 확인이 필요한 휴지통 작업을 엽니다. 제한과 권한은 [가이드](docs/guide.md)를 참조하세요.

‘Default Web Browser’ 또는 ‘Menu Bar App Visibility’를 검색하면 시스템 설정의 해당 제어 항목을 열 수 있습니다. 두 단축 동작에는 손쉬운 사용 접근 권한이 필요합니다. ‘시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용’에서 Keylight를 허용한 뒤 다시 실행하세요. 설정 값은 직접 선택합니다. ‘Displays’ 또는 ‘Accessibility’를 검색하면 시스템 설정의 해당 페이지가 바로 열립니다.

![Keylight search](docs/images/search.png)

## 시작하기

macOS 26 이상과 Swift 6.2 이상이 필요합니다. 빌드하고 여세요:

```sh
brew install webp
scripts/build.sh
open dist/Keylight.app
```

## 단축키

| | |
|---|---|
| ⌘ Space | Keylight 열기 |
| ↑ ↓ / Return | 결과 선택／열기 |
| ⌘ ⇧ H / ⌘ Z | 선택한 앱 제외／실행 취소 |
| ⌘ , | 설정 열기 |
| ⌘ R / ⌘ Q | 앱 새로 고침 / Keylight 종료 |

설정, CLI, 권한 및 글꼴 출처는 [가이드](docs/guide.md)(영어)를 참고하세요. 소스는 [GPL-3.0-only](LICENSE), Doto 글꼴은 [SIL OFL 1.1](Resources/Doto-OFL.txt)을 따릅니다.
