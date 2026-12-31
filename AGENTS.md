# LivBus iOS 개발 규칙

- iOS 앱 또는 위젯을 수정할 때마다 ios/project.yml의 MARKETING_VERSION 패치 번호를 1 올립니다. 1.6.9 다음은 1.6.10, 그다음은 1.6.11입니다.
- 사용자가 직접 요청할 때만 1.7.0처럼 마이너 버전을 올립니다.
- CURRENT_PROJECT_VERSION도 수정마다 1 올립니다.
- Codemagic은 동일한 unsigned IPA를 LivBus_버전.ipa와 LivBus_버전.api로 제공합니다. Sideloadly에는 .ipa를 사용합니다.
