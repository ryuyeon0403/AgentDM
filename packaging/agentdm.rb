# DRAFT — do NOT publish this cask until the DMG is signed with Developer ID and notarized.
# 초안 — Developer ID 서명과 Apple 공증을 받기 전에는 이 cask 를 배포하지 마세요.
# 공증되지 않은 앱은 Homebrew 로 설치해도 Gatekeeper 가 실행을 막습니다.
#
# 공증된 릴리스를 공개한 뒤: version 과 sha256(AgentDM-<version>.dmg.sha256)을 채워
# tap 저장소의 Casks/agentdm.rb 로 복사합니다. 순서: docs/release.ko.md
cask "agentdm" do
  version "0.1.0"
  # 자리표시 값(0 이 64개)이라 이대로는 설치가 실패합니다. 공증된 DMG 의 값으로 바꾸세요.
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/ryuyeon0403/AgentDM/releases/download/v#{version}/AgentDM-#{version}.dmg"
  name "AgentDM"
  desc "Chat app for working with local Claude Code or Codex CLI agents"
  homepage "https://github.com/ryuyeon0403/AgentDM"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "AgentDM.app"

  uninstall quit: "dev.agentdm.app"

  # `brew uninstall --zap` 일 때만: 채팅 기록과 봇 설정까지 지웁니다.
  zap trash: [
    "~/Library/Application Support/AgentDM",
    "~/Library/Caches/dev.agentdm.app",
    "~/Library/Preferences/dev.agentdm.app.plist",
    "~/Library/WebKit/dev.agentdm.app",
  ]

  caveats <<~EOS
    AgentDM needs Claude Code or Codex CLI (either one), installed and signed in.
  EOS
end
