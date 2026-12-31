import Foundation

// 隐私政策正文 8 语全文：每行 8 列 zhHans, zhHant, en, ja, ko, de, fr, es

extension L10n {
    static let tablePrivacy: [String: [String]] = [
        "privacy.effective": [
            "生效日期：2026 年 12 月 27 日",
            "生效日期：2026 年 12 月 27 日",
            "Effective date: December 27, 2026",
            "発効日：2026年12月27日",
            "시행일: 2026년 12월 27일",
            "Gültig ab: 27. Dezember 2026",
            "Date d’entrée en vigueur : 27 décembre 2026",
            "Fecha de vigencia: 27 de diciembre de 2026"
        ],
        "privacy.intro": [
            "NatSSH 不运营任何服务器，不收集、存储或处理你的个人数据。你的配置与凭据只存在这台设备上；只有当你主动使用 AI 聊天、SSH 或 MCP 功能时，数据才会从你的设备直连你自己配置的服务。",
            "NatSSH 不營運任何伺服器，不收集、儲存或處理你的個人資料。你的設定與憑據只存在這台裝置上；只有當你主動使用 AI 聊天、SSH 或 MCP 功能時，資料才會從你的裝置直連你自己設定的服務。",
            "NatSSH operates no servers and does not collect, store or process your personal data. Your configurations and credentials exist only on this device; data leaves it only when you actively use AI chat, SSH or MCP, connecting directly to services you configured yourself.",
            "NatSSH はサーバーを運営しておらず、個人データを収集・保存・処理しません。設定と認証情報はこのデバイスにのみ存在し、AI チャット、SSH、MCP を能動的に使うときにだけ、ご自身で設定したサービスへ直接接続します。",
            "NatSSH는 어떤 서버도 운영하지 않으며 개인정보를 수집·저장·처리하지 않습니다. 설정과 자격 증명은 이 기기에만 있으며, AI 채팅·SSH·MCP를 직접 사용할 때만 본인이 설정한 서비스에 직접 연결됩니다.",
            "NatSSH betreibt keine Server und erhebt, speichert oder verarbeitet keine personenbezogenen Daten. Deine Konfigurationen und Zugangsdaten liegen nur auf diesem Gerät; Daten verlassen es nur, wenn du AI-Chat, SSH oder MCP aktiv nutzt und dich direkt mit selbst eingerichteten Diensten verbindest.",
            "NatSSH n’exploite aucun serveur et ne collecte, ne stocke ni ne traite vos données personnelles. Vos configurations et identifiants n’existent que sur cet appareil ; les données n’en sortent que lorsque vous utilisez activement le chat IA, SSH ou MCP, en vous connectant directement aux services que vous avez configurés.",
            "NatSSH no opera ningún servidor ni recopila, almacena o procesa tus datos personales. Tus configuraciones y credenciales existen solo en este dispositivo; los datos solo salen cuando usas activamente el chat IA, SSH o MCP, conectándote directamente a servicios configurados por ti."
        ],
        "privacy.s1t": ["1. 概述", "1. 概述", "1. Overview", "1. 概要", "1. 개요", "1. Überblick", "1. Aperçu", "1. Resumen"],
        "privacy.s1a": [
            "NatSSH 是运行在你设备上的 SSH 部署与 AI 聊天客户端。它把你的请求从设备直接发往你选定的目标——你的 VPS、你配置的 AI 服务商、你添加的 MCP 服务器——并显示返回结果，中间不经过开发者的任何服务器。",
            "NatSSH 是運行在你裝置上的 SSH 部署與 AI 聊天用戶端。它把你的請求從裝置直接發往你選定的目標——你的 VPS、你設定的 AI 服務商、你新增的 MCP 伺服器——並顯示回傳結果，中間不經過開發者的任何伺服器。",
            "NatSSH is an SSH deployment and AI chat client running on your device. It sends your requests directly from the device to targets you choose — your VPS, your configured AI provider, MCP servers you added — and shows the results, without passing through any developer server.",
            "NatSSH はデバイス上で動作する SSH デプロイと AI チャットのクライアントです。リクエストはデバイスから選択した宛先（VPS、設定した AI プロバイダー、追加した MCP サーバー）へ直接送られ、結果が表示されます。開発者のサーバーは経由しません。",
            "NatSSH는 기기에서 실행되는 SSH 배포 및 AI 채팅 클라이언트입니다. 요청은 기기에서 선택한 대상(VPS, 설정한 AI 제공자, 추가한 MCP 서버)으로 직접 전송되고 결과가 표시되며, 개발자 서버를 거치지 않습니다.",
            "NatSSH ist ein SSH-Bereitstellungs- und AI-Chat-Client auf deinem Gerät. Anfragen gehen direkt vom Gerät an von dir gewählte Ziele — deine VPS, deinen eingerichteten AI-Anbieter, von dir hinzugefügte MCP-Server — und zeigen die Ergebnisse, ohne Server des Entwicklers zu durchlaufen.",
            "NatSSH est un client de déploiement SSH et de chat IA fonctionnant sur votre appareil. Il envoie vos demandes directement depuis l’appareil vers les cibles que vous choisissez — votre VPS, votre fournisseur IA configuré, les serveurs MCP que vous avez ajoutés — et affiche les résultats, sans passer par aucun serveur du développeur.",
            "NatSSH es un cliente de despliegue SSH y chat IA que se ejecuta en tu dispositivo. Envía tus solicitudes directamente desde el dispositivo a los destinos que eliges —tu VPS, tu proveedor de IA configurado, los servidores MCP que añadiste— y muestra los resultados, sin pasar por ningún servidor del desarrollador."
        ],
        "privacy.s2t": ["2. 我们收集的数据", "2. 我們收集的資料", "2. Data we collect", "2. 収集するデータ", "2. 수집하는 데이터", "2. Erhobene Daten", "2. Données collectées", "2. Datos que recopilamos"],
        "privacy.s2a": [
            "无。NatSSH 没有账号系统、分析服务、崩溃上报或广告框架，开发者无法访问你的服务器配置、聊天记录、文件或任何凭据。",
            "無。NatSSH 沒有帳號系統、分析服務、當機回報或廣告框架，開發者無法存取你的伺服器設定、聊天記錄、檔案或任何憑據。",
            "None. NatSSH has no account system, analytics, crash reporting or advertising frameworks, and the developer cannot access your server configurations, chat history, files or any credentials.",
            "ありません。NatSSH にはアカウント、分析、クラッシュレポート、広告フレームワークがなく、開発者がサーバー設定、チャット履歴、ファイル、認証情報にアクセスすることはできません。",
            "없습니다. NatSSH에는 계정 시스템, 분석, 충돌 보고, 광고 프레임워크가 없으며 개발자는 서버 설정, 채팅 기록, 파일, 자격 증명에 접근할 수 없습니다.",
            "Keine. NatSSH hat kein Kontosystem, keine Analyse, keine Absturzberichte und keine Werbe-Frameworks; der Entwickler kann nicht auf deine Serverkonfigurationen, Chatverläufe, Dateien oder Zugangsdaten zugreifen.",
            "Aucune. NatSSH n’a ni système de compte, ni analytique, ni rapport de plantage, ni cadre publicitaire, et le développeur ne peut accéder à vos configurations de serveurs, historiques de chat, fichiers ni identifiants.",
            "Ninguno. NatSSH no tiene sistema de cuentas, analítica, informes de fallos ni marcos publicitarios, y el desarrollador no puede acceder a tus configuraciones de servidores, historial de chat, archivos ni credenciales."
        ],
        "privacy.s3t": ["3. 只存在你设备上的数据", "3. 只存在你裝置上的資料", "3. Data stored only on your device", "3. デバイスにのみ保存されるデータ", "3. 기기에만 저장되는 데이터", "3. Nur auf deinem Gerät gespeicherte Daten", "3. Données stockées uniquement sur votre appareil", "3. Datos almacenados solo en tu dispositivo"],
        "privacy.s3a": [
            "服务器配置与部署预设、聊天记录与附件、技能与记忆库、应用设置与脱敏 App 日志，存放在 App 本地存储中。",
            "伺服器設定與部署預設、聊天記錄與附件、技能與記憶庫、應用程式設定與脫敏 App 日誌，存放在 App 本機儲存中。",
            "Server configurations and deploy presets, chat history and attachments, skills and memory library, app settings and redacted app logs are stored in the app’s local storage.",
            "サーバー設定とデプロイプリセット、チャット履歴と添付ファイル、スキルとメモリライブラリ、アプリ設定とマスク済みアプリログはアプリのローカルストレージに保存されます。",
            "서버 설정과 배포 프리셋, 채팅 기록과 첨부 파일, 스킬과 메모리 라이브러리, 앱 설정과 가려진 앱 로그는 앱 로컬 저장소에 보관됩니다.",
            "Serverkonfigurationen und Bereitstellungs-Presets, Chatverläufe und Anhänge, Fähigkeiten und Gedächtnisbibliothek App-Einstellungen sowie maskierte App-Protokolle liegen im lokalen Speicher der App.",
            "Les configurations de serveurs et préréglages de déploiement, l’historique de chat et les pièces jointes, les compétences et la bibliothèque de mémoire, les réglages de l’app ainsi que les journaux masqués de l’app sont stockés localement dans l’app.",
            "Las configuraciones de servidores y ajustes de despliegue, el historial de chat y adjuntos, las habilidades y la biblioteca de memoria, los ajustes de la app y los registros ocultos de la app se guardan en el almacenamiento local de la app."
        ],
        "privacy.s3b": [
            "SSH 密码、私钥及口令、AI 服务商 API Key、SOCKS5 密码、MCP 令牌，存放在 iOS Keychain 中，仅 NatSSH 可读，不同步到云端。",
            "SSH 密碼、私鑰及口令、AI 服務商 API Key、SOCKS5 密碼、MCP 令牌，存放在 iOS Keychain 中，僅 NatSSH 可讀，不同步到雲端。",
            "SSH passwords, private keys and passphrases, AI provider API keys, SOCKS5 passwords and MCP tokens are stored in the iOS Keychain, readable only by NatSSH and never synced to the cloud.",
            "SSH パスワード、秘密鍵とパスフレーズ、AI プロバイダーの API Key、SOCKS5 パスワード、MCP トークンは iOS Keychain に保存され、NatSSH のみが読み取れ、クラウドに同期されません。",
            "SSH 비밀번호, 개인 키와 패스프레이즈, AI 제공자 API Key, SOCKS5 비밀번호, MCP 토큰은 iOS Keychain에 저장되며 NatSSH만 읽을 수 있고 클라우드에 동기화되지 않습니다.",
            "SSH-Passwörter, Privatschlüssel und Passphrasen, API-Keys der AI-Anbieter, SOCKS5-Passwörter und MCP-Tokens liegen in der iOS Keychain, nur von NatSSH lesbar und nie in die Cloud synchronisiert.",
            "Les mots de passe SSH, clés privées et phrases secrètes, clés API des fournisseurs IA, mots de passe SOCKS5 et jetons MCP sont stockés dans le Keychain iOS, lisibles uniquement par NatSSH et jamais synchronisés dans le cloud.",
            "Las contraseñas SSH, claves privadas y frases de paso, claves API de proveedores de IA, contraseñas SOCKS5 y tokens MCP se guardan en el Keychain de iOS, legibles solo por NatSSH y nunca sincronizados a la nube."
        ],
        "privacy.s3d": [
            "这些数据你可以随时在 App 内逐项删除；删除 App 会清除本地数据，凭据建议删除 App 前先在 App 内逐个清除。",
            "這些資料你可以隨時在 App 內逐項刪除；刪除 App 會清除本機資料，憑據建議刪除 App 前先在 App 內逐個清除。",
            "You can delete any of this data item by item in the app at any time; deleting the app clears local data, and credentials should be cleared one by one in the app before deleting it.",
            "これらのデータはアプリ内でいつでも項目ごとに削除できます。アプリを削除するとローカルデータは消去されます。認証情報は削除前にアプリ内で個別に消去してください。",
            "이 데이터는 앱에서 언제든 항목별로 삭제할 수 있습니다. 앱을 삭제하면 로컬 데이터가 지워지며, 자격 증명은 삭제 전에 앱에서 하나씩 지우는 것이 좋습니다.",
            "Du kannst diese Daten jederzeit einzeln in der App löschen; das Löschen der App entfernt lokale Daten, Zugangsdaten sollten vorher einzeln in der App gelöscht werden.",
            "Vous pouvez supprimer ces données élément par élément dans l’app à tout moment ; supprimer l’app efface les données locales, et les identifiants doivent être effacés un par un dans l’app avant sa suppression.",
            "Puedes eliminar estos datos elemento a elemento en la app en cualquier momento; eliminar la app borra los datos locales, y las credenciales conviene borrarlas una a una en la app antes de eliminarla."
        ],
        "privacy.s4t": ["4. 发往第三方 AI 服务商的数据", "4. 發往第三方 AI 服務商的資料", "4. Data sent to third-party AI providers", "4. 第三者 AI プロバイダーへ送られるデータ", "4. 제3자 AI 제공자에게 전송되는 데이터", "4. An Drittanbieter-AI gesendete Daten", "4. Données envoyées aux fournisseurs IA tiers", "4. Datos enviados a proveedores de IA de terceros"],
        "privacy.s4a": [
            "当你配置 AI 服务商并对话时，以下内容会从你的设备直连该服务商以生成回复：你的消息与当前会话历史、你附带的文件与图片、以及经脱敏处理后的工具执行结果。",
            "當你設定 AI 服務商並對話時，以下內容會從你的裝置直連該服務商以產生回覆：你的訊息與目前會話記錄、你附帶的檔案與圖片、以及經脫敏處理後的工具執行結果。",
            "When you configure an AI provider and chat, the following goes directly from your device to that provider to generate replies: your messages and current conversation history, files and images you attach, and tool results after redaction.",
            "AI プロバイダーを設定してチャットすると、返信生成のため次がデバイスから直接そのプロバイダーへ送られます：メッセージと現在の会話履歴、添付ファイルと画像、秘匿処理後のツール結果。",
            "AI 제공자를 설정하고 대화하면 답글 생성을 위해 다음이 기기에서 해당 제공자로 직접 전송됩니다: 메시지와 현재 대화 기록, 첨부 파일과 이미지, 마스킹 처리된 도구 결과.",
            "Wenn du einen AI-Anbieter einrichtest und chattest, geht Folgendes direkt von deinem Gerät an diesen Anbieter, um Antworten zu erzeugen: deine Nachrichten und der aktuelle Gesprächsverlauf, angehängte Dateien und Bilder sowie Tool-Ergebnisse nach Schwärzung.",
            "Lorsque vous configurez un fournisseur IA et discutez, les éléments suivants vont directement de votre appareil à ce fournisseur pour générer les réponses : vos messages et l’historique de la conversation en cours, les fichiers et images joints, et les résultats d’outils après masquage.",
            "Cuando configuras un proveedor de IA y chateas, lo siguiente va directamente desde tu dispositivo a ese proveedor para generar respuestas: tus mensajes y el historial de la conversación actual, archivos e imágenes adjuntos y resultados de herramientas tras el enmascarado."
        ],
        "privacy.s4b": [
            "SSH 密码、节点配置等已保存凭据不会进入发往服务商的内容；工具结果在发送前会做凭据打码处理，但自动脱敏是启发式的，不能保证拦截所有变体，请勿在服务器输出中主动打印秘密。",
            "SSH 密碼、節點設定等已儲存憑據不會進入發往服務商的內容；工具結果在傳送前會做憑據打碼處理，但自動脫敏是啟發式的，不能保證攔截所有變體，請勿在伺服器輸出中主動列印秘密。",
            "Saved credentials such as SSH passwords and node configurations never enter what is sent to the provider; tool results are masked for credentials before sending, but automatic redaction is heuristic and cannot guarantee catching every variant — do not deliberately print secrets in server output.",
            "SSH パスワードやノード設定などの保存済み認証情報がプロバイダーへ送られる内容に入ることはありません。ツール結果は送信前に認証情報をマスクしますが、自動秘匿はヒューリスティックで全変種の遮断は保証できません。サーバー出力に秘密を意図的に表示しないでください。",
            "SSH 비밀번호, 노드 설정 등 저장된 자격 증명은 제공자에게 전송되는 내용에 들어가지 않습니다. 도구 결과는 전송 전에 자격 증명을 마스킹하지만 자동 마스킹은 휴리스틱이라 모든 변형을 막는다고 보장할 수 없으니 서버 출력에 비밀을 일부러 출력하지 마세요.",
            "Gespeicherte Zugangsdaten wie SSH-Passwörter und Knotenkonfigurationen gelangen nie in die an den Anbieter gesendeten Inhalte; Tool-Ergebnisse werden vor dem Senden geschwärzt, doch automatische Schwärzung ist heuristisch und kann nicht jede Variante abfangen — drucke keine Geheimnisse absichtlich in Serverausgaben.",
            "Les identifiants enregistrés tels que les mots de passe SSH et configurations de nœuds n’entrent jamais dans ce qui est envoyé au fournisseur ; les résultats d’outils sont masqués avant envoi, mais le masquage automatique est heuristique et ne garantit pas d’intercepter toutes les variantes — n’affichez pas volontairement de secrets dans les sorties du serveur.",
            "Las credenciales guardadas, como contraseñas SSH y configuraciones de nodos, nunca entran en lo enviado al proveedor; los resultados de herramientas se enmascaran antes de enviarse, pero el enmascarado automático es heurístico y no garantiza interceptar todas las variantes: no imprimas secretos deliberadamente en la salida del servidor."
        ],
        "privacy.s4c": [
            "数据不经过开发者的服务器。服务商如何处理这些数据，由其自身隐私政策决定；你可以随时移除服务商及其凭据。",
            "資料不經過開發者的伺服器。服務商如何處理這些資料，由其自身隱私政策決定；你可以隨時移除服務商及其憑據。",
            "Data never passes through the developer’s servers. How the provider handles it is governed by its own privacy policy; you can remove the provider and its credentials at any time.",
            "データは開発者のサーバーを経由しません。プロバイダーの取り扱いはそのプライバシーポリシーによります。プロバイダーと認証情報はいつでも削除できます。",
            "데이터는 개발자 서버를 거치지 않습니다. 제공자의 처리 방식은 해당 개인정보 처리방침을 따르며, 제공자와 자격 증명은 언제든 제거할 수 있습니다.",
            "Daten durchlaufen nie Server des Entwicklers. Wie der Anbieter sie behandelt, regelt dessen eigene Datenschutzerklärung; du kannst Anbieter und Zugangsdaten jederzeit entfernen.",
            "Les données ne passent jamais par les serveurs du développeur. Leur traitement par le fournisseur relève de sa propre politique de confidentialité ; vous pouvez retirer le fournisseur et ses identifiants à tout moment.",
            "Los datos nunca pasan por servidores del desarrollador. Cómo los trata el proveedor se rige por su propia política de privacidad; puedes eliminar el proveedor y sus credenciales en cualquier momento."
        ],
        "privacy.s5t": ["5. SSH 与 MCP 直连", "5. SSH 與 MCP 直連", "5. Direct SSH and MCP connections", "5. SSH と MCP の直接接続", "5. SSH 및 MCP 직접 연결", "5. Direkte SSH- und MCP-Verbindungen", "5. Connexions directes SSH et MCP", "5. Conexiones directas SSH y MCP"],
        "privacy.s5a": [
            "SSH 连接从你的设备直连你添加的服务器，凭据只用于登录该服务器。部署时拉取的 Nat-Forge 脚本来自其上游仓库，执行内容以你确认的命令为准。",
            "SSH 連線從你的裝置直連你新增的伺服器，憑據只用於登入該伺服器。部署時拉取的 Nat-Forge 腳本來自其上游倉庫，執行內容以你確認的命令為準。",
            "SSH connections go directly from your device to servers you added, and credentials are used only to log in to that server. The Nat-Forge script fetched at deploy time comes from its upstream repository, and what runs is the command you confirmed.",
            "SSH 接続はデバイスから追加したサーバーへ直接行われ、認証情報はそのサーバーへのログインにのみ使われます。デプロイ時に取得する Nat-Forge スクリプトは上流リポジトリのもので、実行内容は確認したコマンドです。",
            "SSH 연결은 기기에서 추가한 서버로 직접 이루어지며 자격 증명은 해당 서버 로그인에만 사용됩니다. 배포 시 가져오는 Nat-Forge 스크립트는 업스트림 저장소에서 오며, 실행 내용은 확인한 명령입니다.",
            "SSH-Verbindungen gehen direkt von deinem Gerät zu von dir hinzugefügten Servern, Zugangsdaten dienen nur zur Anmeldung an diesem Server. Das bei der Bereitstellung geladene Nat-Forge-Skript stammt aus dessen Upstream-Repository, ausgeführt wird der von dir bestätigte Befehl.",
            "Les connexions SSH vont directement de votre appareil aux serveurs que vous avez ajoutés, et les identifiants ne servent qu’à se connecter à ce serveur. Le script Nat-Forge récupéré lors du déploiement vient de son dépôt amont, et ce qui s’exécute est la commande que vous avez confirmée.",
            "Las conexiones SSH van directamente desde tu dispositivo a los servidores que añadiste, y las credenciales solo se usan para iniciar sesión en ese servidor. El script Nat-Forge descargado al desplegar procede de su repositorio original, y lo que se ejecuta es el comando que confirmaste."
        ],
        "privacy.s5b": [
            "MCP 工具调用从你的设备直连你添加的 MCP 服务器；调用前弹窗确认，参数发送前脱敏，令牌只发往你配置的确切地址。公网地址强制 HTTPS，私网 HTTP 未加密、靠私网隔离与令牌鉴权，界面会明示。",
            "MCP 工具呼叫從你的裝置直連你新增的 MCP 伺服器；呼叫前彈窗確認，參數傳送前脫敏，令牌只發往你設定的確切地址。公網地址強制 HTTPS，私網 HTTP 未加密、靠私網隔離與令牌鑑權，介面會明示。",
            "MCP tool calls go directly from your device to MCP servers you added; each call asks for confirmation first, parameters are redacted before sending, and tokens go only to the exact address you configured. Public addresses require HTTPS; private-network HTTP is unencrypted and relies on network isolation and token authentication, which the interface states plainly.",
            "MCP ツール呼び出しはデバイスから追加した MCP サーバーへ直接行われます。呼び出し前に確認ダイアログが出て、パラメータは送信前に秘匿処理され、トークンは設定した正確なアドレスにのみ送られます。公開アドレスは HTTPS 必須、私設ネットワークの HTTP は未暗号化で、ネットワーク分離とトークン認証に依存することを画面に明示します。",
            "MCP 도구 호출은 기기에서 추가한 MCP 서버로 직접 이루어집니다. 호출 전에 확인 창이 뜨고 매개변수는 전송 전에 마스킹되며 토큰은 설정한 정확한 주소로만 전송됩니다. 공용 주소는 HTTPS가 필수이고 사설망 HTTP는 암호화되지 않아 망 격리와 토큰 인증에 의존함을 화면에 명시합니다.",
            "MCP-Tool-Aufrufe gehen direkt von deinem Gerät zu von dir hinzugefügten MCP-Servern; jeder Aufruf wird vorher bestätigt, Parameter werden vor dem Senden geschwärzt, Tokens gehen nur an die exakt konfigurierte Adresse. Öffentliche Adressen erfordern HTTPS; HTTP im privaten Netz ist unverschlüsselt und stützt sich auf Netzisolation und Token-Authentifizierung, was die Oberfläche klar anzeigt.",
            "Les appels d’outils MCP vont directement de votre appareil aux serveurs MCP que vous avez ajoutés ; chaque appel demande confirmation, les paramètres sont masqués avant envoi et les jetons ne vont qu’à l’adresse exacte configurée. Les adresses publiques exigent HTTPS ; le HTTP en réseau privé n’est pas chiffré et repose sur l’isolation du réseau et l’authentification par jeton, ce que l’interface indique clairement.",
            "Las llamadas a herramientas MCP van directamente desde tu dispositivo a los servidores MCP que añadiste; cada llamada pide confirmación, los parámetros se enmascaran antes de enviarse y los tokens solo van a la dirección exacta configurada. Las direcciones públicas exigen HTTPS; el HTTP en red privada no está cifrado y depende del aislamiento de red y la autenticación por token, lo que la interfaz indica claramente."
        ],
        "privacy.s6t": ["6. 敏感权限", "6. 敏感權限", "6. Sensitive permissions", "6. 機密性の高い権限", "6. 민감한 권한", "6. Sensible Berechtigungen", "6. Autorisations sensibles", "6. Permisos sensibles"],
        "privacy.s6a": [
            "相机与相册：仅在你拍照或选图作为聊天附件时使用，图片只在你发送时发往所选 AI 服务商。",
            "相機與相簿：僅在你拍照或選圖作為聊天附件時使用，圖片只在你傳送時發往所選 AI 服務商。",
            "Camera and photo library: used only when you take or pick a photo as a chat attachment; images go to the selected AI provider only when you send them.",
            "カメラと写真ライブラリ：チャット添付として撮影・選択するときのみ使用し、画像は送信時にのみ選択した AI プロバイダーへ送られます。",
            "카메라와 사진 보관함: 채팅 첨부로 사진을 찍거나 고를 때만 사용하며, 이미지는 보낼 때만 선택한 AI 제공자에게 전송됩니다.",
            "Kamera und Fotomediathek: nur wenn du ein Foto als Chat-Anhang aufnimmst oder auswählst; Bilder gehen erst beim Senden an den gewählten AI-Anbieter.",
            "Appareil photo et photothèque : utilisés uniquement lorsque vous prenez ou choisissez une photo comme pièce jointe ; les images ne vont au fournisseur IA choisi que lorsque vous les envoyez.",
            "Cámara y fototeca: se usan solo cuando haces o eliges una foto como adjunto del chat; las imágenes solo van al proveedor de IA elegido cuando las envías."
        ],
        "privacy.s6b": [
            "麦克风与语音识别：仅在你使用语音输入时启用，识别由系统完成，转写文本进入输入框，不自动发送。",
            "麥克風與語音辨識：僅在你使用語音輸入時啟用，辨識由系統完成，轉寫文字進入輸入框，不自動傳送。",
            "Microphone and speech recognition: enabled only for voice input; recognition is done by the system and the transcript goes into the input box without being sent automatically.",
            "マイクと音声認識：音声入力のときのみ有効で、認識はシステムが行い、文字起こしは入力欄に入り自動送信されません。",
            "마이크와 음성 인식: 음성 입력을 사용할 때만 켜지며 인식은 시스템이 수행하고 전사 텍스트는 입력란에 들어가 자동 전송되지 않습니다.",
            "Mikrofon und Spracherkennung: nur für Spracheingabe aktiv; die Erkennung übernimmt das System, der Text landet im Eingabefeld und wird nicht automatisch gesendet.",
            "Microphone et reconnaissance vocale : activés uniquement pour la saisie vocale ; la reconnaissance est faite par le système et la transcription va dans le champ de saisie sans envoi automatique.",
            "Micrófono y reconocimiento de voz: se activan solo para la entrada de voz; el reconocimiento lo hace el sistema y la transcripción va al cuadro de texto sin enviarse automáticamente."
        ],
        "privacy.s6c": [
            "面容解锁：验证在本机完成，NatSSH 不接触面容数据。",
            "面容解鎖：驗證在本機完成，NatSSH 不接觸面容資料。",
            "Face ID unlock: verification happens on this device; NatSSH never touches Face ID data.",
            "Face ID ロック解除：認証はこのデバイスで完結し、NatSSH が Face ID データに触れることはありません。",
            "Face ID 잠금 해제: 인증은 이 기기에서 이루어지며 NatSSH는 Face ID 데이터에 접근하지 않습니다.",
            "Face-ID-Entsperrung: Die Prüfung erfolgt auf diesem Gerät; NatSSH berührt keine Face-ID-Daten.",
            "Déverrouillage Face ID : la vérification se fait sur cet appareil ; NatSSH ne touche jamais aux données Face ID.",
            "Desbloqueo con Face ID: la verificación ocurre en este dispositivo; NatSSH nunca accede a datos de Face ID."
        ],
        "privacy.s6d": [
            "本地网络：用于连接你配置的局域网或私网地址（如私网 MCP 服务器）。",
            "本機網路：用於連接你設定的區域網路或私網地址（如私網 MCP 伺服器）。",
            "Local network: used to connect to LAN or private-network addresses you configure (such as a private MCP server).",
            "ローカルネットワーク：設定した LAN や私設ネットワークのアドレス（私設 MCP サーバーなど）への接続に使われます。",
            "로컬 네트워크: 설정한 LAN 또는 사설망 주소(예: 사설 MCP 서버)에 연결하는 데 사용됩니다.",
            "Lokales Netzwerk: für Verbindungen zu von dir eingerichteten LAN- oder Privatnetz-Adressen (etwa einem privaten MCP-Server).",
            "Réseau local : utilisé pour se connecter aux adresses LAN ou de réseau privé que vous configurez (comme un serveur MCP privé).",
            "Red local: se usa para conectarse a direcciones LAN o de red privada que configures (como un servidor MCP privado)."
        ],
        "privacy.s7t": ["7. 备份与恢复", "7. 備份與還原", "7. Backup and restore", "7. バックアップと復元", "7. 백업 및 복원", "7. Sichern und Wiederherstellen", "7. Sauvegarde et restauration", "7. Copia de seguridad y restauración"],
        "privacy.s7a": [
            "备份文件由你主动导出到你选择的位置。含凭据的备份使用你设置的密码加密；明文备份不含已存凭据（SSH/API/MCP），聊天与记忆正文按原文备份。备份文件不上传到任何服务器，保管责任在你。",
            "備份檔案由你主動匯出到你選擇的位置。含憑據的備份使用你設定的密碼加密；明文備份不含已存憑據（SSH/API/MCP），聊天與記憶正文按原文備份。備份檔案不上傳到任何伺服器，保管責任在你。",
            "Backup files are exported by you to a location you choose. Backups containing credentials are encrypted with a password you set; plaintext backups contain no stored credentials (SSH/API/MCP); chat and memory text is backed up verbatim. Backup files are never uploaded to any server, and keeping them safe is your responsibility.",
            "バックアップファイルはご自身で選んだ場所へ書き出します。認証情報を含むバックアップは設定したパスワードで暗号化され、平文バックアップには保存済み認証情報（SSH/API/MCP）は含まれず、チャットとメモリ本文は原文のまま含まれます。バックアップがサーバーへアップロードされることはなく、保管はご自身の責任です。",
            "백업 파일은 본인이 선택한 위치로 내보냅니다. 자격 증명이 포함된 백업은 설정한 비밀번호로 암호화되고 평문 백업에는 저장된 자격 증명(SSH/API/MCP)이 없으며 채팅과 메모리 본문은 원문 그대로 백업됩니다. 백업 파일은 어떤 서버에도 업로드되지 않으며 보관 책임은 본인에게 있습니다.",
            "Sicherungsdateien exportierst du selbst an einen Ort deiner Wahl. Sicherungen mit Zugangsdaten sind mit einem von dir gesetzten Passwort verschlüsselt; Klartext-Sicherungen enthalten keine gespeicherten Zugangsdaten (SSH/API/MCP); Chat- und Gedächtnistext wird im Wortlaut gesichert. Sicherungen werden nie auf einen Server hochgeladen, ihre Aufbewahrung liegt bei dir.",
            "Les fichiers de sauvegarde sont exportés par vous vers l’emplacement de votre choix. Les sauvegardes contenant des identifiants sont chiffrées avec un mot de passe que vous définissez ; les sauvegardes en clair ne contiennent aucun identifiant enregistré (SSH/API/MCP) ; le texte des chats et de la mémoire est sauvegardé tel quel. Elles ne sont jamais téléversées vers un serveur et leur conservation vous incombe.",
            "Los archivos de copia los exportas tú a la ubicación que elijas. Las copias con credenciales se cifran con una contraseña que defines; las copias en texto plano no contienen credenciales guardadas (SSH/API/MCP); el texto de chats y memoria se copia tal cual. Nunca se suben a ningún servidor y su custodia es tu responsabilidad."
        ],
        "privacy.s8t": ["8. 跟踪与分析", "8. 追蹤與分析", "8. Tracking and analytics", "8. トラッキングと分析", "8. 추적 및 분석", "8. Tracking und Analyse", "8. Suivi et analytique", "8. Seguimiento y analítica"],
        "privacy.s8a": [
            "NatSSH 不跟踪你：无分析 SDK、无广告、无设备标识收集、无使用统计。",
            "NatSSH 不追蹤你：無分析 SDK、無廣告、無裝置識別收集、無使用統計。",
            "NatSSH does not track you: no analytics SDKs, no ads, no device identifier collection, no usage statistics.",
            "NatSSH は追跡しません。分析 SDK、広告、デバイス識別子の収集、使用統計はありません。",
            "NatSSH는 추적하지 않습니다. 분석 SDK, 광고, 기기 식별자 수집, 사용 통계가 없습니다.",
            "NatSSH verfolgt dich nicht: keine Analyse-SDKs, keine Werbung, keine Gerätekennungen, keine Nutzungsstatistiken.",
            "NatSSH ne vous suit pas : aucun SDK d’analytique, aucune publicité, aucune collecte d’identifiant d’appareil, aucune statistique d’usage.",
            "NatSSH no te rastrea: sin SDK de analítica, sin anuncios, sin recopilación de identificadores del dispositivo y sin estadísticas de uso."
        ],
        "privacy.s9t": ["9. 儿童隐私", "9. 兒童隱私", "9. Children’s privacy", "9. 子どものプライバシー", "9. 아동 개인정보", "9. Datenschutz für Kinder", "9. Vie privée des enfants", "9. Privacidad de menores"],
        "privacy.s9a": [
            "NatSSH 面向服务器管理者，不面向儿童，也不收集任何人的数据。",
            "NatSSH 面向伺服器管理者，不面向兒童，也不收集任何人的資料。",
            "NatSSH is intended for server administrators, is not directed at children, and collects no one’s data.",
            "NatSSH はサーバー管理者向けで、子どもを対象とせず、誰のデータも収集しません。",
            "NatSSH는 서버 관리자를 위한 앱으로 아동을 대상으로 하지 않으며 누구의 데이터도 수집하지 않습니다.",
            "NatSSH richtet sich an Serveradministratoren, nicht an Kinder, und erhebt niemandes Daten.",
            "NatSSH s’adresse aux administrateurs de serveurs, ne vise pas les enfants et ne collecte les données de personne.",
            "NatSSH está dirigido a administradores de servidores, no a menores, y no recopila datos de nadie."
        ],
        "privacy.s10t": ["10. 数据保留与删除", "10. 資料保留與刪除", "10. Data retention and deletion", "10. データの保持と削除", "10. 데이터 보관 및 삭제", "10. Aufbewahrung und Löschung", "10. Conservation et suppression des données", "10. Conservación y eliminación de datos"],
        "privacy.s10a": [
            "数据都在你的设备上，由你完全控制：可在 App 内删除单台服务器、单条会话、记忆或凭据，删除 App 清除本地数据。已发往 AI 服务商的数据，其保留与删除请查阅该服务商的政策。",
            "資料都在你的裝置上，由你完全控制：可在 App 內刪除單台伺服器、單條會話、記憶或憑據，刪除 App 清除本機資料。已發往 AI 服務商的資料，其保留與刪除請查閱該服務商的政策。",
            "Your data stays on your device under your full control: delete individual servers, conversations, memories or credentials in the app, or delete the app to clear local data. For data already sent to an AI provider, see that provider’s policy on retention and deletion.",
            "データはデバイス上にあり、完全にご自身の管理下にあります。アプリ内でサーバー、会話、メモリ、認証情報を個別に削除でき、アプリ削除でローカルデータは消去されます。AI プロバイダーへ送信済みのデータの保持・削除はそのポリシーをご確認ください。",
            "데이터는 기기에 있으며 전적으로 본인이 통제합니다. 앱에서 서버, 대화, 메모리, 자격 증명을 개별 삭제할 수 있고 앱을 삭제하면 로컬 데이터가 지워집니다. AI 제공자에게 이미 전송된 데이터의 보관·삭제는 해당 제공자 정책을 확인하세요.",
            "Deine Daten bleiben auf deinem Gerät unter deiner vollen Kontrolle: Lösche einzelne Server, Gespräche, Erinnerungen oder Zugangsdaten in der App oder lösche die App, um lokale Daten zu entfernen. Für bereits an einen AI-Anbieter gesendete Daten gilt dessen Richtlinie zu Aufbewahrung und Löschung.",
            "Vos données restent sur votre appareil sous votre contrôle total : supprimez serveurs, conversations, mémoires ou identifiants un par un dans l’app, ou supprimez l’app pour effacer les données locales. Pour les données déjà envoyées à un fournisseur IA, consultez sa politique de conservation et de suppression.",
            "Tus datos permanecen en tu dispositivo bajo tu control total: elimina servidores, conversaciones, memorias o credenciales uno a uno en la app, o elimina la app para borrar los datos locales. Para datos ya enviados a un proveedor de IA, consulta su política de conservación y eliminación."
        ],
        "privacy.s11t": ["11. 政策变更", "11. 政策變更", "11. Policy changes", "11. ポリシーの変更", "11. 정책 변경", "11. Änderungen dieser Richtlinie", "11. Modifications de la politique", "11. Cambios en la política"],
        "privacy.s11a": [
            "本政策如有更新，会随 App 新版本发布并更新生效日期。继续使用即视为接受更新后的政策。",
            "本政策如有更新，會隨 App 新版本發布並更新生效日期。繼續使用即視為接受更新後的政策。",
            "If this policy changes, the update will ship with a new app version and a revised effective date. Continued use means you accept the updated policy.",
            "本ポリシーが変更される場合、新しいアプリバージョンと改定された発効日とともに提供されます。継続使用は更新後のポリシーへの同意とみなされます。",
            "이 정책이 변경되면 새 앱 버전과 개정된 시행일과 함께 제공됩니다. 계속 사용하면 업데이트된 정책에 동의한 것으로 봅니다.",
            "Ändert sich diese Richtlinie, erscheint die Aktualisierung mit einer neuen App-Version und neuem Gültigkeitsdatum. Weitere Nutzung gilt als Annahme der aktualisierten Richtlinie.",
            "Si cette politique change, la mise à jour paraîtra avec une nouvelle version de l’app et une date d’entrée en vigueur révisée. La poursuite de l’utilisation vaut acceptation de la politique mise à jour.",
            "Si esta política cambia, la actualización llegará con una nueva versión de la app y una fecha de vigencia revisada. Seguir usándola implica aceptar la política actualizada."
        ]
    ]
}
