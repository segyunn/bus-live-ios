# LivBus Android
Android 8 이상에서 웹 화면을 WebView로 표시하고 위치 추적, TTS, 오디오 포커스, 진행 알림, 홈 위젯을 네이티브로 연결합니다. 웹 주소는 기존 chltmddbsbus.vercel.app을 사용합니다.

## 서명 빌드
Codemagic 팀의 Code signing identities > Android keystores에 릴리스 키스토어를 등록하고 reference name을 livbus_keystore로 지정하세요. 저장소에 키나 비밀번호를 넣지 마세요. 워크플로 LivBus Android APK를 실행하면 Artifacts에서 APK를 받을 수 있습니다. 업데이트할 때 같은 키와 별칭을 유지하세요.

로컬 빌드는 JDK 17, Android SDK 36, Gradle 8.11.1이 필요합니다. CM_KEYSTORE_PATH, CM_KEYSTORE_PASSWORD, CM_KEY_ALIAS, CM_KEY_PASSWORD 환경변수를 설정하고 android에서 gradle :app:assembleRelease를 실행하세요.

Android 시스템과 제조사 정책에 따라 백그라운드 실행 및 진행 알림 표시가 제한될 수 있습니다. 웹 화면과 추적이 살아 있는 동안 서비스를 사용하며 프로세스 종료 시 자동 복구하지 않습니다. 위젯은 현재 진행 알림 상태를 표시합니다.
