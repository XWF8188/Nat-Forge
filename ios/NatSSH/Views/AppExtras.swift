import SwiftUI
import LocalAuthentication
import UIKit

// MARK: - 语言（AppLanguage + L10n 查表）
//
// 覆盖范围：全 App 界面文案（标签/设置/服务器/部署/终端/AI 聊天及子页/弹窗/错误提示）
// 8 语跟随，词条分表在 L10nDeploy/L10nChat/L10nAISettings/L10nServices。
// 例外：服务器日志与命令原文、用户自填内容、
// 发给模型的系统提示词。切换即时生效，存 AppStorage("appLanguage")。

enum AppLanguage: String, CaseIterable, Identifiable {
    case zhHans, zhHant, en, ja, ko, de, fr, es
    var id: String { rawValue }

    /// 语言自身名称（不随当前语言变化，方便用户认出自己要选的语言）
    var displayName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    var localeID: String {
        switch self {
        case .zhHans: return "zh-Hans"
        case .zhHant: return "zh-Hant"
        case .en: return "en"
        case .ja: return "ja"
        case .ko: return "ko"
        case .de: return "de"
        case .fr: return "fr"
        case .es: return "es"
        }
    }
}

enum L10n {
    /// 每行 8 列，顺序与 AppLanguage.allCases 一致：
    /// zhHans, zhHant, en, ja, ko, de, fr, es
    private static let table: [String: [String]] = [
        "tab.servers": ["服务器", "伺服器", "Servers", "サーバー", "서버", "Server", "Serveurs", "Servidores"],
        "tab.ai": ["AI 聊天", "AI 聊天", "AI Chat", "AI チャット", "AI 채팅", "AI-Chat", "Chat IA", "Chat IA"],
        "tab.settings": ["设置", "設定", "Settings", "設定", "설정", "Einstellungen", "Réglages", "Ajustes"],
        "tab.expand": ["展开标签栏", "展開標籤欄", "Expand tab bar", "タブバーを展開", "탭 바 펼치기", "Tab-Leiste erweitern", "Développer la barre d’onglets", "Expandir barra de pestañas"],

        "settings.appearance": ["外观", "外觀", "Appearance", "外観", "외관", "Darstellung", "Apparence", "Apariencia"],
        "settings.displayMode": ["显示模式", "顯示模式", "Display mode", "表示モード", "표시 모드", "Anzeigemodus", "Mode d’affichage", "Modo de visualización"],
        "appearance.system": ["跟随系统", "跟隨系統", "System", "システム", "시스템", "System", "Système", "Sistema"],
        "appearance.light": ["日间", "日間", "Light", "ライト", "라이트", "Hell", "Clair", "Claro"],
        "appearance.dark": ["夜间", "夜間", "Dark", "ダーク", "다크", "Dunkel", "Sombre", "Oscuro"],
        "settings.liquidGlass": ["液态玻璃", "液態玻璃", "Liquid Glass", "Liquid Glass", "Liquid Glass", "Liquid Glass", "Liquid Glass", "Liquid Glass"],
        "settings.glassIntensity": ["玻璃强度", "玻璃強度", "Glass intensity", "ガラス強度", "유리 강도", "Glasintensität", "Intensité du verre", "Intensidad del cristal"],
        "settings.ai": ["AI", "AI", "AI", "AI", "AI", "AI", "IA", "IA"],
        "settings.model": ["模型设置", "模型設定", "Model settings", "モデル設定", "모델 설정", "Modelleinstellungen", "Réglages du modèle", "Ajustes del modelo"],
        "settings.chat": ["聊天设置", "聊天設定", "Chat settings", "チャット設定", "채팅 설정", "Chat-Einstellungen", "Réglages du chat", "Ajustes del chat"],
        "settings.skills": ["技能", "技能", "Skills", "スキル", "스킬", "Fähigkeiten", "Compétences", "Habilidades"],
        "settings.persona": ["人格与规则", "人格與規則", "Persona & rules", "人格とルール", "인격과 규칙", "Persona & Regeln", "Persona et règles", "Persona y reglas"],
        "settings.memory": ["记忆库", "記憶庫", "Memory", "メモリ", "메모리", "Gedächtnis", "Mémoire", "Memoria"],
        "settings.deleteProtection": ["删除保护", "刪除保護", "Delete protection", "削除保護", "삭제 보호", "Löschschutz", "Protection contre la suppression", "Protección contra eliminación"],
        "settings.deleteProtectionNote": ["开启后对应数据不能删除、清空或被备份恢复覆盖；编辑和启停不受影响。", "開啟後對應資料不能刪除、清空或被備份還原覆蓋；編輯和啟停不受影響。", "When on, that data cannot be deleted, cleared or overwritten by backup restore; editing and enable/disable still work.", "オンにすると、そのデータは削除・消去・バックアップ復元による上書きができません。編集と有効/無効は可能です。", "켜면 해당 데이터를 삭제, 비우기 또는 백업 복원으로 덮어쓸 수 없습니다. 편집과 켜기/끄기는 가능합니다.", "Wenn aktiv, können diese Daten nicht gelöscht, geleert oder durch eine Wiederherstellung überschrieben werden; Bearbeiten und Aktivieren bleiben möglich.", "Si activée, ces données ne peuvent pas être supprimées, vidées ni écrasées par une restauration ; l’édition et l’activation restent possibles.", "Si está activa, esos datos no se pueden eliminar, vaciar ni sobrescribir al restaurar; editar y activar sigue funcionando."],
        "settings.deleteProtectionLocked": ["已开启删除保护", "已開啟刪除保護", "Delete protection is on", "削除保護がオンです", "삭제 보호가 켜져 있습니다", "Löschschutz ist aktiv", "Protection contre la suppression activée", "Protección contra eliminación activada"],
        "backup.previewProtected": ["（已开启删除保护，本次不覆盖）", "（已開啟刪除保護，本次不覆蓋）", " (delete protection on; not overwritten)", "（削除保護オン。上書きしません）", " (삭제 보호 켜짐. 덮어쓰지 않음)", " (Löschschutz aktiv; wird nicht überschrieben)", " (protection activée ; non écrasé)", " (protección activada; no se sobrescribe)"],
        "settings.mcp": ["MCP 服务器", "MCP 伺服器", "MCP servers", "MCP サーバー", "MCP 서버", "MCP-Server", "Serveurs MCP", "Servidores MCP"],
        "settings.about": ["关于", "關於", "About", "情報", "정보", "Über", "À propos", "Acerca de"],
        "about.app": ["关于 NatSSH", "關於 NatSSH", "About NatSSH", "NatSSH について", "NatSSH 정보", "Über NatSSH", "À propos d’NatSSH", "Acerca de NatSSH"],
        "about.privacy": ["隐私政策", "隱私政策", "Privacy policy", "プライバシーポリシー", "개인정보 처리방침", "Datenschutz", "Politique de confidentialité", "Política de privacidad"],

        "about.version": ["版本 %@", "版本 %@", "Version %@", "バージョン %@", "버전 %@", "Version %@", "Version %@", "Versión %@"],
        "about.intro": [
            "通过 SSH 在你的 VPS 上一键部署 Nat-Forge 七协议节点，带 AI 聊天、终端与服务器状态监控。",
            "透過 SSH 在你的 VPS 上一鍵部署 Nat-Forge 七協議節點，帶 AI 聊天、終端與伺服器狀態監控。",
            "Deploy Nat-Forge seven-protocol nodes on your VPS over SSH in one tap, with AI chat, a terminal and server status monitoring.",
            "SSH 経由で VPS に Nat-Forge の7プロトコルノードをワンタップでデプロイ。AI チャット、ターミナル、サーバー状態監視付き。",
            "SSH로 VPS에 Nat-Forge 7개 프로토콜 노드를 원터치 배포합니다. AI 채팅, 터미널, 서버 상태 모니터링 포함.",
            "Nat-Forge-Knoten (sieben Protokolle) per SSH mit einem Tipp auf deinem VPS bereitstellen, mit AI-Chat, Terminal und Serverstatus.",
            "Déployez des nœuds Nat-Forge (sept protocoles) sur votre VPS via SSH en un toucher, avec chat IA, terminal et état du serveur.",
            "Despliega nodos Nat-Forge (siete protocolos) en tu VPS por SSH con un toque, con chat IA, terminal y estado del servidor."
        ],
        "about.links": ["链接", "連結", "Links", "リンク", "링크", "Links", "Liens", "Enlaces"],
        "about.homepage": ["项目主页", "專案主頁", "Project homepage", "プロジェクトホームページ", "프로젝트 홈페이지", "Projekt-Homepage", "Page du projet", "Página del proyecto"],
        "about.acknowledgements": ["致谢", "致謝", "Acknowledgements", "謝辞", "감사의 글", "Danksagung", "Remerciements", "Agradecimientos"],
        "about.ackBody": [
            "节点脚本来自 Nat-Forge 项目（与站点生成器同一套），部署时从其仓库实时拉取。MIT 许可证，最低 iOS 26.0。生成器：https://nat.weibreeze.com",
            "節點腳本來自 Nat-Forge 專案（與站點產生器同一套），部署時從其倉庫即時拉取。MIT 授權條款，最低 iOS 26.0。產生器：https://nat.weibreeze.com",
            "Node scripts come from the Nat-Forge project (the same set as the web generator) and are fetched live from its repository at deploy time. MIT license, iOS 26.0 or later. Generator: https://nat.weibreeze.com",
            "ノードスクリプトは Nat-Forge プロジェクトのもので、デプロイ時にリポジトリから取得します。MIT ライセンス、iOS 26.0 以降。",
            "노드 스크립트는 Nat-Forge 프로젝트에서 가져오며 배포 시 저장소에서 실시간으로 받습니다. MIT 라이선스, iOS 26.0 이상.",
            "Das Knoten-Skript stammt aus dem Nat-Forge-Projekt und wird bei der Bereitstellung live aus dessen Repository geladen. MIT-Lizenz, iOS 26.0 oder neuer.",
            "Le script de nœud vient du projet Nat-Forge et est récupéré en direct depuis son dépôt lors du déploiement. Licence MIT, iOS 26.0 ou ultérieur.",
            "El script de nodos procede del proyecto Nat-Forge y se descarga en directo desde su repositorio al desplegar. Licencia MIT, iOS 26.0 o posterior."
        ],

        "backup.title": ["备份与恢复", "備份與還原", "Backup & Restore", "バックアップと復元", "백업 및 복원", "Sichern & Wiederherstellen", "Sauvegarde et restauration", "Copia de seguridad y restauración"],
        "backup.includes": ["备份包含全部数据：", "備份包含全部資料：", "The backup includes all data:", "バックアップには全データが含まれます：", "백업에는 모든 데이터가 포함됩니다:", "Die Sicherung enthält alle Daten:", "La sauvegarde contient toutes les données :", "La copia incluye todos los datos:"],
        "backup.m.servers": ["服务器配置（名称/地址/端口/用户名/登录优先顺序）", "伺服器設定（名稱/地址/連接埠/使用者名稱/登入優先順序）", "Server configs (name/address/port/username/login order)", "サーバー設定（名前/アドレス/ポート/ユーザー名/ログイン順）", "서버 설정(이름/주소/포트/사용자 이름/로그인 순서)", "Serverkonfigurationen (Name/Adresse/Port/Benutzername/Anmeldereihenfolge)", "Configurations des serveurs (nom/adresse/port/utilisateur/ordre de connexion)", "Configuraciones de servidores (nombre/dirección/puerto/usuario/orden de inicio)"],
        "backup.m.presets": ["部署预设（每台服务器的协议与参数）", "部署預設（每台伺服器的協定與參數）", "Deploy presets (protocols and parameters per server)", "デプロイプリセット（サーバーごとのプロトコルとパラメータ）", "배포 프리셋(서버별 프로토콜과 매개변수)", "Bereitstellungs-Presets (Protokolle und Parameter je Server)", "Préréglages de déploiement (protocoles et paramètres par serveur)", "Ajustes de despliegue (protocolos y parámetros por servidor)"],
        "backup.m.hostkeys": ["主机指纹记录（TOFU）", "主機指紋記錄（TOFU）", "Host key fingerprints (TOFU)", "ホスト鍵フィンガープリント（TOFU）", "호스트 키 지문(TOFU)", "Host-Key-Fingerabdrücke (TOFU)", "Empreintes de clés d’hôte (TOFU)", "Huellas de claves de host (TOFU)"],
        "backup.m.providers": ["AI 服务商配置与当前使用中的服务商", "AI 服務商設定與目前使用中的服務商", "AI provider configs and the active provider", "AI プロバイダー設定と使用中のプロバイダー", "AI 제공자 설정과 현재 사용 중인 제공자", "AI-Anbieterkonfigurationen und aktiver Anbieter", "Configurations des fournisseurs IA et fournisseur actif", "Configuraciones de proveedores de IA y proveedor activo"],
        "backup.m.chats": ["AI 聊天设置、聊天历史、已发送消息、打开中的会话", "AI 聊天設定、聊天記錄、已傳送訊息、開啟中的會話", "AI chat settings, history, sent messages and open chats", "AI チャット設定、履歴、送信済みメッセージ、開いているチャット", "AI 채팅 설정, 기록, 보낸 메시지, 열린 채팅", "AI-Chat-Einstellungen, Verlauf, gesendete Nachrichten und offene Chats", "Réglages du chat IA, historique, messages envoyés et chats ouverts", "Ajustes del chat IA, historial, mensajes enviados y chats abiertos"],
        "backup.m.skills": ["技能（含自建）与启用状态", "技能（含自建）與啟用狀態", "Skills (including custom) and their enabled state", "スキル（自作を含む）と有効状態", "스킬(사용자 제작 포함)과 활성화 상태", "Fähigkeiten (inkl. eigene) und Aktivierungsstatus", "Compétences (y compris personnalisées) et leur état", "Habilidades (incluidas las personalizadas) y su estado"],
        "backup.m.context": ["人格与规则文件（IDENTITY / SOUL / USER / AGENTS，含个人画像与规则，明文备份勿外发）", "人格與規則檔案（IDENTITY / SOUL / USER / AGENTS，含個人畫像與規則，明文備份勿外發）", "Persona & rule files (IDENTITY / SOUL / USER / AGENTS; includes personal profile and rules — do not share plain backups)", "人格とルールのファイル（IDENTITY / SOUL / USER / AGENTS）", "인격과 규칙 파일(IDENTITY / SOUL / USER / AGENTS)", "Persona- & Regeldateien (IDENTITY / SOUL / USER / AGENTS)", "Fichiers persona et règles (IDENTITY / SOUL / USER / AGENTS)", "Archivos de persona y reglas (IDENTITY / SOUL / USER / AGENTS)"],
        "backup.m.memory": ["记忆库", "記憶庫", "Memory library", "メモリライブラリ", "메모리 라이브러리", "Gedächtnisbibliothek", "Bibliothèque de mémoire", "Biblioteca de memoria"],
        "backup.m.mcp": ["MCP 服务器配置与工具清单指纹", "MCP 伺服器設定與工具清單指紋", "MCP server configs and tool-list fingerprints", "MCP サーバー設定とツールリストのフィンガープリント", "MCP 서버 설정과 도구 목록 지문", "MCP-Serverkonfigurationen und Tool-Listen-Fingerabdrücke", "Configurations des serveurs MCP et empreintes des listes d’outils", "Configuraciones de servidores MCP y huellas de listas de herramientas"],
        "backup.m.usageStats": ["各模型 Token 用量统计（全局累计）", "各模型 Token 用量統計（全域累計）", "Per-model token usage stats (global totals)", "モデル別 Token 使用量統計（全体累計）", "모델별 토큰 사용량 통계(전체 누적)", "Token-Verbrauchsstatistik nach Modell (Gesamtsummen)", "Statistiques d’utilisation de tokens par modèle (totaux globaux)", "Estadísticas de uso de tokens por modelo (totales globales)"],
        "backup.m.settings": ["状态阈值、外观/液态玻璃、语言、设置页折叠状态", "狀態閾值、外觀/液態玻璃、語言、設定頁折疊狀態", "Status thresholds, appearance/Liquid Glass, language, settings collapse state", "状態のしきい値、外観/Liquid Glass、言語、設定の折りたたみ状態", "상태 임계값, 외관/Liquid Glass, 언어, 설정 접힘 상태", "Status-Schwellen, Darstellung/Liquid Glass, Sprache, Einklappstatus der Einstellungen", "Seuils d’état, apparence/Liquid Glass, langue, état replié des réglages", "Umbrales de estado, apariencia/Liquid Glass, idioma, estado contraído de ajustes"],
        "backup.m.snippets": ["终端命令片段", "終端命令片段", "Terminal command snippets", "ターミナルコマンドスニペット", "터미널 명령 스니펫", "Terminal-Befehlsschnipsel", "Extraits de commandes du terminal", "Fragmentos de comandos del terminal"],
        "backup.m.credentials": ["凭据：SSH 密码/私钥/私钥口令、API Key、SOCKS5 密码、MCP 令牌", "憑據：SSH 密碼/私鑰/私鑰口令、API Key、SOCKS5 密碼、MCP 令牌", "Credentials: SSH password/private key/passphrase, API keys, SOCKS5 password, MCP tokens", "認証情報：SSH パスワード/秘密鍵/パスフレーズ、API Key、SOCKS5 パスワード、MCP トークン", "자격 증명: SSH 비밀번호/개인 키/패스프레이즈, API Key, SOCKS5 비밀번호, MCP 토큰", "Zugangsdaten: SSH-Passwort/Privatschlüssel/Passphrase, API-Keys, SOCKS5-Passwort, MCP-Tokens", "Identifiants : mot de passe SSH/clé privée/phrase secrète, clés API, mot de passe SOCKS5, jetons MCP", "Credenciales: contraseña SSH/clave privada/frase de paso, claves API, contraseña SOCKS5, tokens MCP"],
        "backup.noteEncrypted": [
            "凭据只进加密备份，用你设的密码加密（PBKDF2 + AES-256-GCM）。忘记备份密码无法恢复凭据。面容解锁开关不随备份迁移。",
            "憑據只進加密備份，用你設的密碼加密（PBKDF2 + AES-256-GCM）。忘記備份密碼無法還原憑據。面容解鎖開關不隨備份遷移。",
            "Credentials go only into the encrypted backup, protected by your password (PBKDF2 + AES-256-GCM). If you forget the backup password, credentials cannot be recovered. The Face ID unlock switch does not migrate.",
            "認証情報は暗号化バックアップにのみ入り、設定したパスワードで保護されます（PBKDF2 + AES-256-GCM）。パスワードを忘れると認証情報は復元できません。Face ID ロックのスイッチは移行されません。",
            "자격 증명은 암호화된 백업에만 들어가며 설정한 비밀번호로 보호됩니다(PBKDF2 + AES-256-GCM). 백업 비밀번호를 잊으면 자격 증명을 복원할 수 없습니다. Face ID 잠금 스위치는 이전되지 않습니다.",
            "Zugangsdaten kommen nur in die verschlüsselte Sicherung, geschützt durch dein Passwort (PBKDF2 + AES-256-GCM). Vergisst du das Sicherungspasswort, sind sie nicht wiederherstellbar. Der Face-ID-Schalter wird nicht mit übertragen.",
            "Les identifiants ne vont que dans la sauvegarde chiffrée, protégée par votre mot de passe (PBKDF2 + AES-256-GCM). Si vous oubliez ce mot de passe, les identifiants sont irrécupérables. L’interrupteur Face ID ne migre pas.",
            "Las credenciales solo van en la copia cifrada, protegida con tu contraseña (PBKDF2 + AES-256-GCM). Si olvidas la contraseña, las credenciales no se pueden recuperar. El interruptor de Face ID no se migra."
        ],
        "backup.notePlain": [
            "明文备份不含已存凭据（SSH/API/MCP），聊天与记忆正文按原文备份；导入后 SSH 密码/私钥、API Key、MCP 令牌需逐个重填。",
            "明文備份不含已存憑據（SSH/API/MCP），聊天與記憶正文按原文備份；匯入後 SSH 密碼/私鑰、API Key、MCP 令牌需逐個重填。",
            "A plain backup contains no stored credentials (SSH/API/MCP); chat and memory text is backed up verbatim; after importing, SSH passwords/private keys, API keys and MCP tokens must be re-entered one by one.",
            "平文バックアップには保存済み認証情報（SSH/API/MCP）は含まれず、チャットとメモリ本文は原文のまま含まれます。インポート後、SSH パスワード/秘密鍵、API Key、MCP トークンを1つずつ再入力する必要があります。",
            "평문 백업에는 저장된 자격 증명(SSH/API/MCP)이 없으며 채팅과 메모리 본문은 원문 그대로 백업됩니다. 가져온 뒤 SSH 비밀번호/개인 키, API Key, MCP 토큰을 하나씩 다시 입력해야 합니다.",
            "Eine unverschlüsselte Sicherung enthält keine gespeicherten Zugangsdaten (SSH/API/MCP); Chat- und Gedächtnistext wird im Wortlaut gesichert; nach dem Import müssen SSH-Passwörter/Privatschlüssel, API-Keys und MCP-Tokens einzeln neu eingegeben werden.",
            "Une sauvegarde en clair ne contient aucun identifiant enregistré (SSH/API/MCP) ; le texte des chats et de la mémoire est sauvegardé tel quel ; après l’import, mots de passe SSH/clés privées, clés API et jetons MCP doivent être ressaisis un par un.",
            "Una copia sin cifrar no contiene credenciales guardadas (SSH/API/MCP); el texto de chats y memoria se copia tal cual; tras importarla, las contraseñas SSH/claves privadas, claves API y tokens MCP deben volver a introducirse uno a uno."
        ],
        "backup.encryptedToggle": ["加密备份（含凭据）", "加密備份（含憑據）", "Encrypted backup (with credentials)", "暗号化バックアップ（認証情報含む）", "암호화 백업(자격 증명 포함)", "Verschlüsselte Sicherung (mit Zugangsdaten)", "Sauvegarde chiffrée (avec identifiants)", "Copia cifrada (con credenciales)"],
        "backup.passwordPlaceholder": ["备份密码（至少 8 位）", "備份密碼（至少 8 位）", "Backup password (at least 8 characters)", "バックアップパスワード（8文字以上）", "백업 비밀번호(8자 이상)", "Sicherungspasswort (mindestens 8 Zeichen)", "Mot de passe de sauvegarde (8 caractères minimum)", "Contraseña de la copia (mínimo 8 caracteres)"],
        "backup.passwordConfirm": ["再输入一次确认", "再輸入一次確認", "Enter again to confirm", "確認のため再入力", "확인하려면 다시 입력", "Zur Bestätigung erneut eingeben", "Saisissez à nouveau pour confirmer", "Introdúcela de nuevo para confirmar"],
        "backup.export": ["导出备份文件", "匯出備份檔案", "Export backup file", "バックアップを書き出す", "백업 파일 내보내기", "Sicherungsdatei exportieren", "Exporter le fichier de sauvegarde", "Exportar archivo de copia"],
        "backup.import": ["导入备份文件", "匯入備份檔案", "Import backup file", "バックアップを読み込む", "백업 파일 가져오기", "Sicherungsdatei importieren", "Importer le fichier de sauvegarde", "Importar archivo de copia"],
        "backup.importNote": [
            "导入只覆盖备份中选中的数据，未选类别保留现有数据（先校验、失败自动回滚）。导入完成后立即生效，无需重启。",
            "匯入只覆蓋備份中選取的資料，未選類別保留現有資料（先校驗、失敗自動回滾）。匯入完成後立即生效，無需重啟。",
            "Importing overwrites only the selected categories in the backup; unselected categories keep current data (validated first, auto-rollback on failure). It takes effect immediately, no restart needed.",
            "インポートは選択されたカテゴリだけを上書きし、未選択は保持します（事前検証、失敗時は自動ロールバック）。完了後すぐに反映されます。",
            "가져오기는 선택한 범주만 덮어쓰고 선택하지 않은 범주는 유지합니다(먼저 검증, 실패 시 자동 롤백). 완료 후 바로 적용됩니다.",
            "Der Import überschreibt nur ausgewählte Kategorien; nicht ausgewählte bleiben erhalten (vorher geprüft, bei Fehler automatisches Zurücksetzen). Er wirkt sofort.",
            "L’import écrase uniquement les catégories sélectionnées ; les autres sont conservées (validation préalable, retour automatique en cas d’échec). Il s’applique immédiatement.",
            "La importación sobrescribe solo las categorías seleccionadas; las no seleccionadas se conservan (validación previa, reversión automática si falla). Surte efecto de inmediato."
        ],
        "backup.exportFailed": ["导出失败：%@", "匯出失敗：%@", "Export failed: %@", "書き出しに失敗しました：%@", "내보내기 실패: %@", "Export fehlgeschlagen: %@", "Échec de l’export : %@", "Error al exportar: %@"],
        "backup.exportDone": ["备份已导出。妥善保管备份文件与密码。", "備份已匯出。妥善保管備份檔案與密碼。", "Backup exported. Keep the file and password safe.", "バックアップを書き出しました。ファイルとパスワードを大切に保管してください。", "백업을 내보냈습니다. 파일과 비밀번호를 안전하게 보관하세요.", "Sicherung exportiert. Datei und Passwort sicher aufbewahren.", "Sauvegarde exportée. Conservez le fichier et le mot de passe en sécurité.", "Copia exportada. Guarda el archivo y la contraseña en un lugar seguro."],
        "backup.readFailed": ["读取失败：%@", "讀取失敗：%@", "Read failed: %@", "読み込みに失敗しました：%@", "읽기 실패: %@", "Lesen fehlgeschlagen: %@", "Échec de lecture : %@", "Error de lectura: %@"],
        "backup.importTitle": ["导入备份？", "匯入備份？", "Import backup?", "バックアップを読み込みますか？", "백업을 가져올까요?", "Sicherung importieren?", "Importer la sauvegarde ?", "¿Importar la copia?"],
        "backup.importPassword": ["备份密码（明文备份留空）", "備份密碼（明文備份留空）", "Backup password (leave empty for plain backup)", "バックアップパスワード（平文の場合は空欄）", "백업 비밀번호(평문 백업은 비워 두기)", "Sicherungspasswort (bei unverschlüsselter Sicherung leer lassen)", "Mot de passe de sauvegarde (vide pour une sauvegarde en clair)", "Contraseña de la copia (vacía si no está cifrada)"],
        "backup.validatePreview": ["校验并预览", "校驗並預覽", "Validate and preview", "検証してプレビュー", "검증하고 미리보기", "Prüfen und Vorschau", "Valider et prévisualiser", "Validar y previsualizar"],
        "backup.importPasswordNote": [
            "加密备份请填导出时设的密码；明文备份留空。校验通过后还会再确认一次覆盖。",
            "加密備份請填匯出時設的密碼；明文備份留空。校驗通過後還會再確認一次覆蓋。",
            "For an encrypted backup, enter the password set at export; leave empty for a plain backup. You will confirm the overwrite once more after validation.",
            "暗号化バックアップは書き出し時のパスワードを入力し、平文の場合は空欄にしてください。検証後、上書きをもう一度確認します。",
            "암호화 백업은 내보낼 때 설정한 비밀번호를 입력하고, 평문 백업은 비워 두세요. 검증 후 덮어쓰기를 한 번 더 확인합니다.",
            "Bei verschlüsselter Sicherung das beim Export gesetzte Passwort eingeben; bei unverschlüsselter leer lassen. Nach der Prüfung wird das Überschreiben noch einmal bestätigt.",
            "Pour une sauvegarde chiffrée, saisissez le mot de passe défini à l’export ; laissez vide pour une sauvegarde en clair. L’écrasement sera confirmé une seconde fois après validation.",
            "Para una copia cifrada, introduce la contraseña fijada al exportar; déjala vacía si no está cifrada. Tras validar, confirmarás la sobrescritura una vez más."
        ],
        "backup.confirmOverwriteTitle": ["确认覆盖现有数据？", "確認覆蓋現有資料？", "Overwrite current data?", "現在のデータを上書きしますか？", "현재 데이터를 덮어쓸까요?", "Aktuelle Daten überschreiben?", "Écraser les données actuelles ?", "¿Sobrescribir los datos actuales?"],
        "backup.previewCategories": ["将覆盖以下选中类别（未选类别保留）：", "將覆蓋以下選取類別（未選類別保留）：", "Selected categories to overwrite (unselected are kept):", "上書きする選択カテゴリ（未選択は保持）：", "덮어쓸 선택 범주(선택하지 않은 범주는 유지):", "Ausgewählte Kategorien werden überschrieben (andere bleiben):", "Catégories sélectionnées à écraser (les autres sont conservées) :", "Categorías seleccionadas a sobrescribir (las demás se conservan):"],
        "backup.previewEmptyCategory": ["（备份中无数据，导入将清空此类别）", "（備份中無資料，匯入將清空此類別）", " (no data in backup; importing clears this category)", "（バックアップにデータなし。インポートでこのカテゴリを消去）", " (백업에 데이터 없음. 가져오면 이 범주를 비움)", " (keine Daten in der Sicherung; Import leert diese Kategorie)", " (aucune donnée ; l’import vide cette catégorie)", " (sin datos; la importación vacía esta categoría)"],
        "backup.previewPlainCredentialClear": ["明文备份不含已存凭据（SSH/API/MCP），聊天与记忆正文按原文备份：导入选中的服务器、AI 服务商或 MCP 时，本机对应旧密码、私钥、API Key 与令牌会被清除，导入后需重填。", "明文備份不含已存憑據（SSH/API/MCP），聊天與記憶正文按原文備份：匯入選取的伺服器、AI 服務商或 MCP 時，本機對應舊密碼、私鑰、API Key 與令牌會被清除，匯入後需重填。", "Plain backup has no stored credentials (SSH/API/MCP); chat and memory text is backed up verbatim: importing selected servers, AI providers or MCP clears the matching local passwords, private keys, API keys and tokens; re-enter them afterwards.", "平文バックアップには保存済み認証情報（SSH/API/MCP）はなく、チャットとメモリ本文は原文のまま含まれます。選択したサーバー、AI プロバイダー、MCP をインポートすると、対応するローカルのパスワード、秘密鍵、API Key、トークンが消去されます。", "평문 백업에는 저장된 자격 증명(SSH/API/MCP)이 없으며 채팅과 메모리 본문은 원문 그대로 백업됩니다. 선택한 서버, AI 제공자 또는 MCP를 가져오면 해당 로컬 비밀번호, 개인 키, API Key, 토큰이 지워집니다.", "Unverschlüsselte Sicherung ohne gespeicherte Zugangsdaten (SSH/API/MCP), Chat- und Gedächtnistext im Wortlaut: Beim Import ausgewählter Server, KI-Anbieter oder MCP werden passende lokale Passwörter, Privatschlüssel, API-Keys und Tokens gelöscht.", "Sauvegarde en clair sans identifiants enregistrés (SSH/API/MCP), texte des chats et de la mémoire tel quel : l’import des serveurs, fournisseurs IA ou MCP sélectionnés efface les mots de passe, clés privées, clés API et jetons locaux correspondants.", "Copia sin cifrar sin credenciales guardadas (SSH/API/MCP), texto de chats y memoria tal cual: importar servidores, proveedores IA o MCP seleccionados borra las contraseñas, claves privadas, claves API y tokens locales correspondientes."],
        "backup.overwrite": ["覆盖导入", "覆蓋匯入", "Overwrite and import", "上書きして読み込む", "덮어쓰고 가져오기", "Überschreiben und importieren", "Écraser et importer", "Sobrescribir e importar"],
        "backup.previewWithCred": ["备份时间 %@，来自 App v%@，含凭据。选中类别将被覆盖，未选类别保留，此操作不可撤销。", "備份時間 %@，來自 App v%@，含憑據。選取類別將被覆蓋，未選類別保留，此操作不可撤銷。", "Backup from %@, app v%@, includes credentials. Selected categories will be overwritten; unselected categories are kept. This cannot be undone.", "バックアップ日時 %@、アプリ v%@、認証情報を含みます。選択カテゴリが上書きされ、未選択は保持されます。取り消しできません。", "백업 시간 %@, 앱 v%@, 자격 증명 포함. 선택한 범주가 덮어써지고 선택하지 않은 범주는 유지됩니다. 되돌릴 수 없습니다.", "Sicherung vom %@, App v%@, enthält Zugangsdaten. Ausgewählte Kategorien werden überschrieben; andere bleiben erhalten. Nicht rückgängig zu machen.", "Sauvegarde du %@, app v%@, identifiants inclus. Les catégories sélectionnées seront écrasées ; les autres sont conservées. Irréversible.", "Copia del %@, app v%@, incluye credenciales. Se sobrescribirán las categorías seleccionadas; las demás se conservan. No se puede deshacer."],
        "backup.previewNoCred": ["备份时间 %@，来自 App v%@，不含已存凭据（SSH/API/MCP），聊天与记忆正文按原文备份，导入后需重填。选中类别将被覆盖，未选类别保留，此操作不可撤销。", "備份時間 %@，來自 App v%@，不含已存憑據（SSH/API/MCP），聊天與記憶正文按原文備份，匯入後需重填。選取類別將被覆蓋，未選類別保留，此操作不可撤銷。", "Backup from %@, app v%@, no stored credentials (SSH/API/MCP), chat and memory text backed up verbatim; re-enter credentials after importing. Selected categories will be overwritten; unselected categories are kept. This cannot be undone.", "バックアップ日時 %@、アプリ v%@、保存済み認証情報（SSH/API/MCP）なし、チャットとメモリ本文は原文のまま。インポート後に再入力が必要です。選択カテゴリが上書きされ、未選択は保持されます。取り消しできません。", "백업 시간 %@, 앱 v%@, 저장된 자격 증명(SSH/API/MCP) 없음, 채팅과 메모리 본문은 원문 그대로 백업됨. 가져온 뒤 다시 입력해야 합니다. 선택한 범주가 덮어써지고 선택하지 않은 범주는 유지됩니다. 되돌릴 수 없습니다.", "Sicherung vom %@, App v%@, keine gespeicherten Zugangsdaten (SSH/API/MCP), Chat- und Gedächtnistext im Wortlaut; danach neu eingeben. Ausgewählte Kategorien werden überschrieben; andere bleiben erhalten. Nicht rückgängig zu machen.", "Sauvegarde du %@, app v%@, sans identifiants enregistrés (SSH/API/MCP), texte des chats et de la mémoire tel quel ; à ressaisir après l’import. Les catégories sélectionnées seront écrasées ; les autres sont conservées. Irréversible.", "Copia del %@, app v%@, sin credenciales guardadas (SSH/API/MCP), texto de chats y memoria tal cual; vuelve a introducirlas tras importar. Se sobrescribirán las categorías seleccionadas; las demás se conservan. No se puede deshacer."],
        "backup.importDone": ["导入完成，数据已生效。", "匯入完成，資料已生效。", "Import complete. Your data is now in effect.", "インポート完了。データは反映されています。", "가져오기 완료. 데이터가 적용되었습니다.", "Import abgeschlossen. Die Daten sind wirksam.", "Import terminé. Les données sont appliquées.", "Importación completada. Los datos ya están aplicados."],
        "backup.importFailed": ["导入失败，现有数据已回滚：%@", "匯入失敗，現有資料已回滾：%@", "Import failed; current data was rolled back: %@", "インポートに失敗し、現在のデータを復元しました：%@", "가져오기 실패, 현재 데이터를 되돌렸습니다: %@", "Import fehlgeschlagen; aktuelle Daten wurden zurückgesetzt: %@", "Échec de l’import ; données actuelles restaurées : %@", "Error al importar; se restauraron los datos actuales: %@"],
        "backup.err.notBackup": ["这不是 NatSSH 备份文件。", "這不是 NatSSH 備份檔案。", "This is not an NatSSH backup file.", "これは NatSSH のバックアップファイルではありません。", "NatSSH 백업 파일이 아닙니다.", "Dies ist keine NatSSH-Sicherungsdatei.", "Ce n’est pas un fichier de sauvegarde NatSSH.", "Este no es un archivo de copia de NatSSH."],
        "backup.err.unsupportedVersion": ["备份版本 v%@ 比当前 App 支持的 v%@ 新，请先升级 App 再导入。", "備份版本 v%@ 比目前 App 支援的 v%@ 新，請先升級 App 再匯入。", "Backup version v%@ is newer than this app supports (v%@). Update the app first.", "バックアップのバージョン v%@ はこのアプリの対応 v%@ より新しいため、先にアプリを更新してください。", "백업 버전 v%@가 이 앱이 지원하는 v%@보다 최신입니다. 먼저 앱을 업데이트하세요.", "Sicherungsversion v%@ ist neuer als von dieser App unterstützt (v%@). Bitte zuerst die App aktualisieren.", "La version de sauvegarde v%@ est plus récente que celle prise en charge (v%@). Mettez d’abord l’app à jour.", "La versión de la copia v%@ es más nueva que la compatible (v%@). Actualiza primero la app."],
        "backup.err.wrongPassword": ["备份密码不对，解密失败。现有数据未改动。", "備份密碼不對，解密失敗。現有資料未改動。", "Wrong backup password; decryption failed. Current data unchanged.", "バックアップパスワードが違い、復号に失敗しました。現在のデータは変更されていません。", "백업 비밀번호가 틀려 복호화에 실패했습니다. 현재 데이터는 변경되지 않았습니다.", "Falsches Sicherungspasswort; Entschlüsselung fehlgeschlagen. Aktuelle Daten unverändert.", "Mot de passe de sauvegarde incorrect ; déchiffrement impossible. Données actuelles inchangées.", "Contraseña de la copia incorrecta; no se pudo descifrar. Los datos actuales no han cambiado."],
        "backup.err.corrupted": ["备份文件已损坏或内容不完整。现有数据未改动。", "備份檔案已損壞或內容不完整。現有資料未改動。", "The backup file is corrupted or incomplete. Current data unchanged.", "バックアップファイルが破損しているか不完全です。現在のデータは変更されていません。", "백업 파일이 손상되었거나 불완전합니다. 현재 데이터는 변경되지 않았습니다.", "Die Sicherungsdatei ist beschädigt oder unvollständig. Aktuelle Daten unverändert.", "Le fichier de sauvegarde est corrompu ou incomplet. Données actuelles inchangées.", "El archivo de copia está dañado o incompleto. Los datos actuales no han cambiado."],

        "settings.statusThresholds": ["状态阈值", "狀態閾值", "Status thresholds", "状態のしきい値", "상태 임계값", "Status-Schwellen", "Seuils d’état", "Umbrales de estado"],
        "thresholds.enable": ["按占用变色", "依用量變色", "Color by usage", "使用率で色分け", "사용량에 따라 색상 변경", "Farbe nach Auslastung", "Colorer selon l’usage", "Colorear según el uso"],
        "thresholds.enableDesc": [
            "开启后，CPU、内存、硬盘圆环按占用变色；关闭后恢复固定颜色。",
            "開啟後，CPU、記憶體、硬碟圓環依用量變色；關閉後恢復固定顏色。",
            "When on, CPU, memory and disk rings change color with usage; when off, fixed colors apply.",
            "オンで CPU・メモリ・ディスクのリングが使用率で色分けされ、オフで固定色に戻ります。",
            "켜면 CPU·메모리·디스크 링이 사용량에 따라 색이 바뀌고, 끄면 고정 색상이 적용됩니다.",
            "Aktiv: CPU-, Speicher- und Festplattenringe wechseln die Farbe nach Auslastung. Aus: feste Farben.",
            "Activé, les anneaux CPU, mémoire et disque changent de couleur selon l’usage ; désactivé, couleurs fixes.",
            "Al activarlo, los anillos de CPU, memoria y disco cambian de color según el uso; al desactivarlo, colores fijos."
        ],
        "thresholds.desc": [
            "低于黄线为绿色，黄线至红线为黄色，达到红线为红色。圆环与百分比同步变色。",
            "低於黃線為綠色，黃線至紅線為黃色，達到紅線為紅色。圓環與百分比同步變色。",
            "Below yellow: green. Yellow to red: yellow. At red: red. Ring and percentage change together.",
            "黄ライン未満は緑、黄〜赤は黄、赤以上は赤。リングと表示が同期して変わります。",
            "노란 선 미만은 녹색, 노란 선~빨간 선은 노란색, 빨간 선 이상은 빨간색. 링과 숫자가 함께 바뀝니다.",
            "Unter Gelb grün, Gelb bis Rot gelb, ab Rot rot. Ring und Prozentzahl wechseln gemeinsam.",
            "Sous le jaune : vert ; du jaune au rouge : jaune ; au rouge : rouge. Anneau et pourcentage synchronisés.",
            "Bajo la amarilla: verde. De amarilla a roja: amarillo. En la roja: rojo. Anillo y porcentaje a la vez."
        ],
        "thresholds.yellow": ["黄线", "黃線", "Yellow line", "黄ライン", "노란 선", "Gelbe Linie", "Seuil jaune", "Línea amarilla"],
        "thresholds.red": ["红线", "紅線", "Red line", "赤ライン", "빨간 선", "Rote Linie", "Seuil rouge", "Línea roja"],
        "thresholds.memory": ["内存", "記憶體", "Memory", "メモリ", "메모리", "Speicher", "Mémoire", "Memoria"],
        "thresholds.disk": ["硬盘", "硬碟", "Disk", "ディスク", "디스크", "Festplatte", "Disque", "Disco"],
        "thresholds.cpuDesc": [
            "达到黄线变黄，达到红线变红。",
            "達到黃線變黃，達到紅線變紅。",
            "Yellow at the yellow line, red at the red line.",
            "黄ラインで黄、赤ラインで赤になります。",
            "노란 선에서 노란색, 빨간 선에서 빨간색으로 바뀝니다.",
            "Gelb an der gelben Linie, Rot an der roten Linie.",
            "Jaune au seuil jaune, rouge au seuil rouge.",
            "Amarillo en la línea amarilla, rojo en la roja."
        ],
        "thresholds.memoryDesc": [
            "达到黄线变黄，达到红线变红。",
            "達到黃線變黃，達到紅線變紅。",
            "Yellow at the yellow line, red at the red line.",
            "黄ラインで黄、赤ラインで赤になります。",
            "노란 선에서 노란색, 빨간 선에서 빨간색으로 바뀝니다.",
            "Gelb an der gelben Linie, Rot an der roten Linie.",
            "Jaune au seuil jaune, rouge au seuil rouge.",
            "Amarillo en la línea amarilla, rojo en la roja."
        ],
        "thresholds.diskDesc": [
            "达到黄线变黄，达到红线变红，便于提前发现空间不足。",
            "達到黃線變黃，達到紅線變紅，便於提前發現空間不足。",
            "Yellow at the yellow line, red at the red line, so low space is spotted early.",
            "黄ラインで黄、赤ラインで赤になり、空き不足に早く気づけます。",
            "노란 선에서 노란색, 빨간 선에서 빨간색으로 바뀌어 공간 부족을 일찍 알 수 있습니다.",
            "Gelb an der gelben Linie, Rot an der roten Linie, damit knapper Platz früh auffällt.",
            "Jaune au seuil jaune, rouge au seuil rouge, pour repérer tôt un disque presque plein.",
            "Amarillo en la línea amarilla, rojo en la roja, para detectar pronto la falta de espacio."
        ],
        "thresholds.pushNote": [
            "黄线须低于红线，超出时另一条自动调整。也可点百分比直接输入。",
            "黃線須低於紅線，超出時另一條自動調整。也可點百分比直接輸入。",
            "Yellow must stay below red; the other line adjusts automatically. Tap a percentage to type it.",
            "黄ラインは赤ライン未満に保たれ、もう一方が自動調整されます。パーセントをタップして入力も可能です。",
            "노란 선은 빨간 선보다 낮아야 하며 다른 선이 자동 조정됩니다. 퍼센트를 눌러 입력할 수도 있습니다.",
            "Gelb muss unter Rot bleiben; die andere Linie passt sich an. Prozentzahl antippen zum Eingeben.",
            "Le jaune doit rester sous le rouge ; l’autre seuil s’ajuste. Touchez un pourcentage pour le saisir.",
            "La amarilla debe quedar bajo la roja; la otra línea se ajusta. Toca un porcentaje para escribirlo."
        ],
        "thresholds.editHint": [
            "输入 0–100 的整数。黄线须低于红线，超出时另一条自动调整。",
            "輸入 0–100 的整數。黃線須低於紅線，超出時另一條自動調整。",
            "Enter a whole number, 0–100. Yellow must stay below red; the other line adjusts automatically.",
            "0〜100 の整数を入力。黄ラインは赤ライン未満に保たれ、もう一方が自動調整されます。",
            "0–100 사이 정수 입력. 노란 선은 빨간 선보다 낮아야 하며 다른 선이 자동 조정됩니다.",
            "Ganze Zahl von 0 bis 100. Gelb muss unter Rot bleiben; die andere Linie passt sich an.",
            "Nombre entier de 0 à 100. Le jaune doit rester sous le rouge ; l’autre seuil s’ajuste.",
            "Número entero de 0 a 100. La amarilla debe quedar bajo la roja; la otra línea se ajusta."
        ],
        "thresholds.normal": ["正常", "正常", "Normal", "正常", "정상", "Normal", "Normal", "Normal"],
        "thresholds.high": ["偏高", "偏高", "High", "高め", "높음", "Hoch", "Élevé", "Alto"],
        "thresholds.critical": ["警告", "警告", "Critical", "警告", "경고", "Kritisch", "Critique", "Crítico"],

        "settings.general": ["通用", "一般", "General", "一般", "일반", "Allgemein", "Général", "General"],
        "settings.language": ["语言", "語言", "Language", "言語", "언어", "Sprache", "Langue", "Idioma"],
        "settings.languageCoverage": [
            "全 App 界面跟随此语言（日志与命令原文除外）。",
            "全 App 介面跟隨此語言（日誌與命令原文除外）。",
            "The whole app interface follows this language (except logs and command output).",
            "アプリ全体の画面がこの言語に従います（ログとコマンド出力は除く）。",
            "앱 전체 화면이 이 언어를 따릅니다(로그와 명령 출력 제외).",
            "Die gesamte App-Oberfläche folgt dieser Sprache (außer Protokollen und Befehlsausgaben).",
            "Toute l’interface de l’app suit cette langue (sauf journaux et sorties de commandes).",
            "Toda la interfaz de la app sigue este idioma (excepto registros y salida de comandos)."
        ],

        "settings.faceID": ["面容解锁", "面容解鎖", "Face ID unlock", "Face ID ロック", "Face ID 잠금 해제", "Face ID-Entsperrung", "Déverrouillage Face ID", "Desbloqueo con Face ID"],
        "faceID.desc": [
            "开启后，启动 App 或后台停留超过 30 秒返回时需验证（面容或设备密码）。",
            "開啟後，啟動 App 或背景停留超過 30 秒返回時需驗證（面容或裝置密碼）。",
            "When on, launch or return after 30+ seconds in background requires Face ID or passcode.",
            "オンにすると、起動時や 30 秒以上のバックグラウンド復帰時に Face ID またはパスコードが必要です。",
            "켜면 앱 실행 시 또는 백그라운드 30초 이상 후 복귀 시 Face ID 또는 기기 암호가 필요합니다.",
            "Aktiv: Beim Start oder nach über 30 Sekunden im Hintergrund ist Face ID oder Gerätecode erforderlich.",
            "Activé, le lancement ou le retour après plus de 30 s en arrière-plan exige Face ID ou le code.",
            "Al activarlo, abrir la app o volver tras más de 30 s en segundo plano requiere Face ID o código."
        ],
        "faceID.unavailable": ["此设备无法使用面容解锁", "此裝置無法使用面容解鎖", "Face ID is unavailable on this device", "このデバイスでは Face ID を使えません", "이 기기에서는 Face ID를 사용할 수 없습니다", "Face ID ist auf diesem Gerät nicht verfügbar", "Face ID n’est pas disponible sur cet appareil", "Face ID no está disponible en este dispositivo"],
        "faceID.notEnrolled": ["尚未设置面容，请先在系统设置里录入面容", "尚未設定面容，請先在系統設定裡錄入面容", "Face ID is not set up yet; enroll it in system Settings first", "Face ID が未設定です。先にシステム設定で登録してください", "Face ID가 설정되지 않았습니다. 먼저 시스템 설정에서 등록하세요", "Face ID ist noch nicht eingerichtet; bitte zuerst in den Systemeinstellungen einrichten", "Face ID n’est pas encore configuré ; configurez-le d’abord dans les Réglages système", "Face ID aún no está configurado; configúralo primero en Ajustes del sistema"],
        "faceID.noPasscode": ["设备未设置密码，无法开启", "裝置未設定密碼，無法開啟", "No device passcode is set, so this can’t be turned on", "デバイスパスコード未設定のためオンにできません", "기기 암호가 없어 켤 수 없습니다", "Kein Gerätecode gesetzt; kann nicht aktiviert werden", "Aucun code d’appareil ; activation impossible", "No hay código del dispositivo; no se puede activar"],
        "faceID.reasonEnable": ["验证身份以开启面容解锁", "驗證身分以開啟面容解鎖", "Authenticate to turn on Face ID unlock", "Face ID ロックをオンにするには認証してください", "Face ID 잠금을 켜려면 인증하세요", "Authentifizieren, um Face ID-Entsperrung zu aktivieren", "Authentifiez-vous pour activer le déverrouillage Face ID", "Autentícate para activar el desbloqueo con Face ID"],
        "faceID.reasonDisable": ["验证身份以关闭面容解锁", "驗證身分以關閉面容解鎖", "Authenticate to turn off Face ID unlock", "Face ID ロックをオフにするには認証してください", "Face ID 잠금을 끄려면 인증하세요", "Authentifizieren, um Face ID-Entsperrung zu deaktivieren", "Authentifiez-vous pour désactiver le déverrouillage Face ID", "Autentícate para desactivar el desbloqueo con Face ID"],
        "faceID.reasonUnlock": ["验证身份以解锁 NatSSH", "驗證身分以解鎖 NatSSH", "Authenticate to unlock NatSSH", "NatSSH のロックを解除するには認証してください", "NatSSH 잠금을 해제하려면 인증하세요", "Authentifizieren, um NatSSH zu entsperren", "Authentifiez-vous pour déverrouiller NatSSH", "Autentícate para desbloquear NatSSH"],
        "lock.title": ["NatSSH 已锁定", "NatSSH 已鎖定", "NatSSH is locked", "NatSSH はロックされています", "NatSSH가 잠겼습니다", "NatSSH ist gesperrt", "NatSSH est verrouillé", "NatSSH está bloqueado"],
        "lock.subtitle": ["用面容或设备密码解锁", "用面容或裝置密碼解鎖", "Unlock with Face ID or your device passcode", "Face ID またはデバイスパスコードで解除", "Face ID 또는 기기 암호로 잠금 해제", "Mit Face ID oder Gerätecode entsperren", "Déverrouillez avec Face ID ou le code de l’appareil", "Desbloquea con Face ID o el código del dispositivo"],
        "lock.unlock": ["解锁", "解鎖", "Unlock", "ロック解除", "잠금 해제", "Entsperren", "Déverrouiller", "Desbloquear"],
        "auth.failed": ["验证失败，请重试", "驗證失敗，請重試", "Authentication failed; try again", "認証に失敗しました。もう一度お試しください", "인증에 실패했습니다. 다시 시도하세요", "Authentifizierung fehlgeschlagen; bitte erneut versuchen", "Échec de l’authentification ; réessayez", "Autenticación fallida; inténtalo de nuevo"],
        "auth.cancelled": ["已取消验证", "已取消驗證", "Authentication cancelled", "認証をキャンセルしました", "인증이 취소되었습니다", "Authentifizierung abgebrochen", "Authentification annulée", "Autenticación cancelada"],
        "auth.lockout": ["面容已锁定，请用设备密码解锁", "面容已鎖定，請用裝置密碼解鎖", "Face ID is locked; unlock with your device passcode", "Face ID がロックされています。デバイスパスコードで解除してください", "Face ID가 잠겼습니다. 기기 암호로 잠금을 해제하세요", "Face ID ist gesperrt; bitte mit Gerätecode entsperren", "Face ID est verrouillé ; déverrouillez avec le code de l’appareil", "Face ID está bloqueado; desbloquea con el código del dispositivo"],

        "settings.storage": ["缓存数据", "快取資料", "Storage", "ストレージ", "저장 공간", "Speicher", "Stockage", "Almacenamiento"],
        "settings.expandSection": ["点按展开", "點按展開", "Tap to expand", "タップして展開", "탭하여 펼치기", "Tippen zum Ausklappen", "Toucher pour déplier", "Toca para expandir"],
        "settings.collapseSection": ["点按折叠", "點按折疊", "Tap to collapse", "タップして折りたたむ", "탭하여 접기", "Tippen zum Einklappen", "Toucher pour replier", "Toca para contraer"],
        "cache.total": ["缓存占用", "快取佔用", "Cache size", "キャッシュ使用量", "캐시 사용량", "Cache-Größe", "Taille du cache", "Tamaño de la caché"],
        "cache.attachments": ["AI 附件文件", "AI 附件檔案", "AI attachment files", "AI 添付ファイル", "AI 첨부 파일", "AI-Anhangdateien", "Pièces jointes IA", "Archivos adjuntos de IA"],
        "cache.backdrop": ["背景图内存缓存", "背景圖記憶體快取", "Backdrop image memory cache", "背景画像メモリキャッシュ", "배경 이미지 메모리 캐시", "Hintergrundbild-Speicher-Cache", "Cache mémoire de l’image de fond", "Caché en memoria de la imagen de fondo"],
        "cache.url": ["网络缓存（磁盘+内存）", "網路快取（磁碟+記憶體）", "Network cache (disk + memory)", "ネットワークキャッシュ（ディスク+メモリ）", "네트워크 캐시(디스크+메모리)", "Netzwerk-Cache (Festplatte + Speicher)", "Cache réseau (disque + mémoire)", "Caché de red (disco + memoria)"],
        "cache.temp": ["临时目录", "暫存目錄", "Temporary files", "一時ファイル", "임시 파일", "Temporäre Dateien", "Fichiers temporaires", "Archivos temporales"],
        "cache.clear": ["清理缓存", "清理快取", "Clear cache", "キャッシュを削除", "캐시 지우기", "Cache leeren", "Vider le cache", "Borrar caché"],
        "cache.clearSelected": ["清理所选", "清理所選", "Clear selected", "選択項目を削除", "선택 항목 지우기", "Auswahl leeren", "Nettoyer la sélection", "Borrar seleccionados"],
        "cache.selectHint": [
            "勾选要清理的项目，可多选。",
            "勾選要清理的項目，可多選。",
            "Select the items to clear; multiple selection allowed.",
            "削除する項目を選択してください（複数可）。",
            "지울 항목을 선택하세요(복수 선택 가능).",
            "Zu leerende Einträge auswählen (Mehrfachauswahl möglich).",
            "Sélectionnez les éléments à nettoyer (sélection multiple).",
            "Selecciona los elementos a borrar (selección múltiple)."
        ],
        "cache.selectedTotal": ["所选占用", "所選佔用", "Selected size", "選択項目の使用量", "선택 항목 사용량", "Auswahl-Größe", "Taille de la sélection", "Tamaño seleccionado"],
        "cache.clearing": ["清理中…", "清理中…", "Clearing…", "削除中…", "지우는 중…", "Wird geleert…", "Nettoyage…", "Borrando…"],
        "cache.refresh": ["重新计算", "重新計算", "Recalculate", "再計算", "다시 계산", "Neu berechnen", "Recalculer", "Recalcular"],
        "cache.confirmTitle": ["清理缓存？", "清理快取？", "Clear cache?", "キャッシュを削除しますか？", "캐시를 지울까요?", "Cache leeren?", "Vider le cache ?", "¿Borrar la caché?"],
        "cache.note": [
            "仅删除勾选项目，不影响服务器、聊天、技能、记忆与凭据。删除的附件将无法在历史中打开。",
            "僅刪除勾選項目，不影響伺服器、聊天、技能、記憶與憑據。刪除的附件將無法在歷史中開啟。",
            "Deletes only selected items. Servers, chats, skills, memory and credentials are kept; deleted attachments will no longer open.",
            "選択項目のみ削除。サーバー・チャット・スキル・メモリ・認証情報は保持され、削除した添付は開けなくなります。",
            "선택 항목만 삭제합니다. 서버·채팅·스킬·메모리·자격 증명은 유지되며, 삭제된 첨부는 열리지 않습니다.",
            "Löscht nur Ausgewähltes. Server, Chats, Fähigkeiten, Gedächtnis und Zugangsdaten bleiben; gelöschte Anhänge öffnen nicht mehr.",
            "Supprime uniquement la sélection. Serveurs, chats, compétences, mémoire et identifiants sont conservés ; les pièces jointes supprimées ne s’ouvriront plus.",
            "Solo borra lo seleccionado. Se conservan servidores, chats, habilidades, memoria y credenciales; los adjuntos borrados ya no se abrirán."
        ],
        "cache.cleared": ["已释放", "已釋放", "Freed", "解放しました", "확보했습니다", "Freigegeben", "Libéré", "Liberado"],
        "cache.skipped": ["个文件正在使用，未能删除", "個檔案正在使用，未能刪除", "file(s) in use could not be deleted", "個のファイルが使用中のため削除できませんでした", "개 파일이 사용 중이라 삭제하지 못했습니다", "Datei(en) in Verwendung konnten nicht gelöscht werden", "fichier(s) en cours d’utilisation non supprimés", "archivo(s) en uso no se pudieron borrar"],

        "common.cancel": ["取消", "取消", "Cancel", "キャンセル", "취소", "Abbrechen", "Annuler", "Cancelar"],
        "common.delete": ["删除", "刪除", "Delete", "削除", "삭제", "Löschen", "Supprimer", "Eliminar"],
        "common.save": ["保存", "儲存", "Save", "保存", "저장", "Speichern", "Enregistrer", "Guardar"],
        "common.on": ["开", "開", "On", "オン", "켜짐", "Ein", "Activé", "Activado"],
        "common.off": ["关", "關", "Off", "オフ", "꺼짐", "Aus", "Désactivé", "Desactivado"],
        "common.switch": ["开关", "開關", "Switch", "スイッチ", "스위치", "Schalter", "Interrupteur", "Interruptor"],
        "common.slideToConfirm": ["向右拖动到底部以确认", "向右拖動到底部以確認", "Drag right to the end to confirm", "右端までドラッグして確認", "오른쪽 끝까지 끌어 확인", "Zum Bestätigen ganz nach rechts ziehen", "Glissez jusqu’au bout à droite pour confirmer", "Arrastra hasta el final a la derecha para confirmar"],
        "common.searching": ["搜索中…", "搜尋中…", "Searching…", "検索中…", "검색 중…", "Suchen…", "Recherche…", "Buscando…"],
        "common.searchReturn": ["按回车完成", "按 Enter 完成", "Press Return to finish", "Return キーで完了", "Return 키를 눌러 완료", "Mit Eingabetaste abschließen", "Appuyez sur Retour pour terminer", "Pulsa Intro para terminar"],
        "common.search": ["搜索", "搜尋", "Search", "検索", "검색", "Suchen", "Rechercher", "Buscar"],
        "common.edit": ["编辑", "編輯", "Edit", "編集", "편집", "Bearbeiten", "Modifier", "Editar"],

        "servers.empty": ["还没有服务器", "還沒有伺服器", "No servers yet", "サーバーがまだありません", "아직 서버가 없습니다", "Noch keine Server", "Aucun serveur pour le moment", "Aún no hay servidores"],
        "servers.emptyHint": ["点右上角 + 添加你的 VPS，\n之后选协议一键部署就行。", "點右上角 + 新增你的 VPS，\n之後選協定一鍵部署就行。", "Tap + at the top right to add your VPS,\nthen pick a protocol to deploy.", "右上の + で VPS を追加し、\nプロトコルを選んでデプロイできます。", "오른쪽 위 + 를 눌러 VPS를 추가하고\n프로토콜을 골라 배포하세요.", "Tippe oben rechts auf +, um deinen VPS hinzuzufügen,\ndann Protokoll wählen und bereitstellen.", "Touchez + en haut à droite pour ajouter votre VPS,\npuis choisissez un protocole à déployer.", "Toca + arriba a la derecha para añadir tu VPS\ny luego elige un protocolo para desplegar."],
        "servers.add": ["添加服务器", "新增伺服器", "Add server", "サーバーを追加", "서버 추가", "Server hinzufügen", "Ajouter un serveur", "Añadir servidor"],
        "servers.edit": ["编辑服务器", "編輯伺服器", "Edit server", "サーバーを編集", "서버 편집", "Server bearbeiten", "Modifier le serveur", "Editar servidor"],
        "servers.delete": ["删除服务器", "刪除伺服器", "Delete server", "サーバーを削除", "서버 삭제", "Server löschen", "Supprimer le serveur", "Eliminar servidor"],
        "servers.deleteThis": ["删除这台 VPS", "刪除這台 VPS", "Delete this VPS", "この VPS を削除", "이 VPS 삭제", "Diesen VPS löschen", "Supprimer ce VPS", "Eliminar este VPS"],
        "servers.deleteTitle": ["删除这台 VPS？", "刪除這台 VPS？", "Delete this VPS?", "この VPS を削除しますか？", "이 VPS를 삭제할까요?", "Diesen VPS löschen?", "Supprimer ce VPS ?", "¿Eliminar este VPS?"],
        "servers.deleteMsg": [
            "只删 App 里保存的这台服务器、它的 SSH 密码/私钥/私钥口令和部署预设（含固定 Token），不影响 VPS 本身和上面已部署的节点。",
            "只刪 App 裡儲存的這台伺服器、它的 SSH 密碼/私鑰/私鑰口令和部署預設（含固定 Token），不影響 VPS 本身和上面已部署的節點。",
            "Only removes this server, its SSH password/private key/passphrase and deploy preset (including any fixed token) from the app. The VPS itself and deployed nodes are unaffected.",
            "アプリに保存されたこのサーバー、SSH パスワード/秘密鍵/パスフレーズ、デプロイプリセット（固定トークンを含む）のみ削除します。VPS 本体とデプロイ済みノードには影響しません。",
            "앱에 저장된 이 서버, SSH 비밀번호/개인 키/패스프레이즈, 배포 프리셋(고정 토큰 포함)만 삭제합니다. VPS 자체와 배포된 노드에는 영향이 없습니다.",
            "Entfernt nur diesen Server, sein SSH-Passwort/Privatschlüssel/Passphrase und sein Bereitstellungs-Preset (inkl. festem Token) aus der App. Der VPS selbst und bereitgestellte Knoten bleiben unberührt.",
            "Supprime uniquement ce serveur, son mot de passe SSH/clé privée/phrase secrète et son préréglage de déploiement (jeton fixe inclus) dans l’app. Le VPS et les nœuds déployés ne sont pas affectés.",
            "Solo elimina este servidor, su contraseña SSH/clave privada/frase de paso y su ajuste de despliegue (incluido el token fijo) de la app. El VPS y los nodos desplegados no se ven afectados."
        ],
        "servers.sort": ["服务器排序", "伺服器排序", "Reorder servers", "サーバー並び替え", "서버 순서 변경", "Server sortieren", "Réordonner les serveurs", "Reordenar servidores"],
        "servers.sortDone": ["完成排序", "完成排序", "Done reordering", "並び替え完了", "순서 변경 완료", "Sortieren fertig", "Réordonnancement terminé", "Reordenación terminada"],
        "servers.moveUp": ["上移", "上移", "Move up", "上へ移動", "위로 이동", "Nach oben", "Monter", "Subir"],
        "servers.moveDown": ["下移", "下移", "Move down", "下へ移動", "아래로 이동", "Nach unten", "Descendre", "Bajar"],
        "server.namePlaceholder": ["名称（随便起，如 韩国机）", "名稱（隨便起，如 韓國機）", "Name (e.g. Korea box)", "名前（例：韓国機）", "이름(예: 한국 서버)", "Name (z. B. Korea-Server)", "Nom (ex. serveur Corée)", "Nombre (p. ej. servidor Corea)"],
        "server.hostPlaceholder": ["主机 IP 或域名", "主機 IP 或網域名稱", "Host IP or domain", "ホスト IP またはドメイン", "호스트 IP 또는 도메인", "Host-IP oder Domain", "IP ou domaine de l’hôte", "IP o dominio del host"],
        "server.sshPort": ["SSH 端口", "SSH 連接埠", "SSH port", "SSH ポート", "SSH 포트", "SSH-Port", "Port SSH", "Puerto SSH"],
        "server.login": ["登录", "登入", "Login", "ログイン", "로그인", "Anmeldung", "Connexion", "Inicio de sesión"],
        "server.loginFooter": [
            "密码和私钥可同时保存，都只存在手机 Keychain 里，不上传。登录按优先顺序尝试，第一种失败自动回退第二种；清空哪套就删哪套，至少保留一套。",
            "密碼和私鑰可同時儲存，都只存在手機 Keychain 裡，不上傳。登入按優先順序嘗試，第一種失敗自動回退第二種；清空哪套就刪哪套，至少保留一套。",
            "Password and private key can both be saved; both stay in the phone Keychain and are never uploaded. Login tries them in the chosen order and falls back automatically. Clearing one deletes it; keep at least one.",
            "パスワードと秘密鍵は両方保存でき、どちらも端末の Keychain のみに保存されアップロードされません。選択した順に試行し、失敗時は自動で切り替えます。空にした方は削除され、少なくとも一方は必要です。",
            "비밀번호와 개인 키를 모두 저장할 수 있으며, 둘 다 휴대폰 Keychain에만 저장되고 업로드되지 않습니다. 선택한 순서로 시도하고 실패하면 자동 전환합니다. 비운 쪽은 삭제되며 최소 하나는 필요합니다.",
            "Passwort und Privatschlüssel können beide gespeichert werden; beide bleiben im Keychain des Telefons und werden nie hochgeladen. Die Anmeldung versucht sie in der gewählten Reihenfolge mit automatischem Rückfall. Leeren löscht die jeweilige Angabe; mindestens eine muss bleiben.",
            "Mot de passe et clé privée peuvent être enregistrés ensemble ; ils restent dans le trousseau du téléphone et ne sont jamais envoyés. La connexion les essaie dans l’ordre choisi avec repli automatique. Vider un champ le supprime ; gardez-en au moins un.",
            "La contraseña y la clave privada pueden guardarse juntas; ambas quedan en el llavero del teléfono y nunca se suben. El inicio de sesión las prueba en el orden elegido con alternativa automática. Vaciar una la elimina; conserva al menos una."
        ],
        "server.username": ["用户名", "使用者名稱", "Username", "ユーザー名", "사용자 이름", "Benutzername", "Nom d’utilisateur", "Nombre de usuario"],
        "server.sshPassword": ["SSH 密码", "SSH 密碼", "SSH password", "SSH パスワード", "SSH 비밀번호", "SSH-Passwort", "Mot de passe SSH", "Contraseña SSH"],
        "server.showPassword": ["显示密码", "顯示密碼", "Show password", "パスワードを表示", "비밀번호 표시", "Passwort anzeigen", "Afficher le mot de passe", "Mostrar contraseña"],
        "server.hidePassword": ["隐藏密码", "隱藏密碼", "Hide password", "パスワードを隠す", "비밀번호 숨기기", "Passwort ausblenden", "Masquer le mot de passe", "Ocultar contraseña"],
        "server.portError": ["SSH 端口要填数字，一般是 22。", "SSH 連接埠要填數字，一般是 22。", "SSH port must be a number, usually 22.", "SSH ポートは数字で入力してください（通常 22）。", "SSH 포트는 숫자여야 합니다(보통 22).", "SSH-Port muss eine Zahl sein, meist 22.", "Le port SSH doit être un nombre, en général 22.", "El puerto SSH debe ser un número, normalmente 22."],
        "server.credentialError": ["密码和私钥至少填一套。", "密碼和私鑰至少填一套。", "Enter a password, a private key, or both.", "パスワードか秘密鍵の少なくとも一方を入力してください。", "비밀번호나 개인 키 중 최소 하나를 입력하세요.", "Passwort, Privatschlüssel oder beides eingeben.", "Saisissez un mot de passe, une clé privée, ou les deux.", "Introduce una contraseña, una clave privada o ambas."],
        "server.authPriority": ["登录优先", "登入優先", "Login order", "ログイン順", "로그인 순서", "Anmeldereihenfolge", "Ordre de connexion", "Orden de inicio"],
        "server.privateKeyFirst": ["私钥优先", "私鑰優先", "Key first", "鍵を優先", "키 우선", "Schlüssel zuerst", "Clé d’abord", "Clave primero"],
        "server.passwordFirst": ["密码优先", "密碼優先", "Password first", "パスワード優先", "비밀번호 우선", "Passwort zuerst", "Mot de passe d’abord", "Contraseña primero"],
        "server.privateKey": ["SSH 私钥", "SSH 私鑰", "SSH private key", "SSH 秘密鍵", "SSH 개인 키", "SSH-Privatschlüssel", "Clé privée SSH", "Clave privada SSH"],
        "server.privateKeyEmpty": ["私钥（未填写，点开粘贴）", "私鑰（未填寫，點開貼上）", "Private key (empty, tap to paste)", "秘密鍵（未入力、タップして貼り付け）", "개인 키(비어 있음, 눌러 붙여넣기)", "Privatschlüssel (leer, tippen zum Einfügen)", "Clé privée (vide, toucher pour coller)", "Clave privada (vacía, toca para pegar)"],
        "server.privateKeySaved": ["私钥已保存（点开查看/编辑）", "私鑰已儲存（點開查看/編輯）", "Private key saved (tap to view/edit)", "秘密鍵を保存済み（タップして表示/編集）", "개인 키 저장됨(눌러 보기/편집)", "Privatschlüssel gespeichert (tippen zum Ansehen/Bearbeiten)", "Clé privée enregistrée (toucher pour voir/modifier)", "Clave privada guardada (toca para ver/editar)"],
        "server.showPrivateKey": ["显示私钥", "顯示私鑰", "Show private key", "秘密鍵を表示", "개인 키 표시", "Privatschlüssel anzeigen", "Afficher la clé privée", "Mostrar clave privada"],
        "server.hidePrivateKey": ["隐藏私钥", "隱藏私鑰", "Hide private key", "秘密鍵を隠す", "개인 키 숨기기", "Privatschlüssel ausblenden", "Masquer la clé privée", "Ocultar clave privada"],
        "server.privateKeyHint": ["粘贴 OpenSSH 私钥全文（Ed25519/ECDSA/RSA，含 BEGIN/END 两行）。对应公钥要先加入服务器 authorized_keys。", "貼上 OpenSSH 私鑰全文（Ed25519/ECDSA/RSA，含 BEGIN/END 兩行）。對應公鑰要先加入伺服器 authorized_keys。", "Paste the full OpenSSH private key (Ed25519/ECDSA/RSA, including BEGIN/END lines). Add the matching public key to the server’s authorized_keys first.", "OpenSSH 秘密鍵の全文を貼り付けてください（Ed25519/ECDSA/RSA、BEGIN/END 行を含む）。対応する公開鍵を先にサーバーの authorized_keys に追加してください。", "OpenSSH 개인 키 전체를 붙여넣으세요(Ed25519/ECDSA/RSA, BEGIN/END 줄 포함). 대응 공개 키를 먼저 서버 authorized_keys에 추가하세요.", "Vollständigen OpenSSH-Privatschlüssel einfügen (Ed25519/ECDSA/RSA, inkl. BEGIN/END-Zeilen). Den passenden öffentlichen Schlüssel zuerst in authorized_keys des Servers eintragen.", "Collez la clé privée OpenSSH complète (Ed25519/ECDSA/RSA, lignes BEGIN/END incluses). Ajoutez d’abord la clé publique correspondante dans authorized_keys du serveur.", "Pega la clave privada OpenSSH completa (Ed25519/ECDSA/RSA, incluidas las líneas BEGIN/END). Añade antes la clave pública correspondiente a authorized_keys del servidor."],
        "server.clearPrivateKey": ["清除私钥", "清除私鑰", "Clear private key", "秘密鍵を消去", "개인 키 지우기", "Privatschlüssel löschen", "Effacer la clé privée", "Borrar clave privada"],
        "server.privateKeyPassphrase": ["私钥口令（无口令不用填）", "私鑰口令（無口令不用填）", "Key passphrase (leave empty if none)", "鍵のパスフレーズ（なければ空欄）", "키 패스프레이즈(없으면 비워 두기)", "Schlüssel-Passphrase (leer lassen, falls keine)", "Phrase secrète de la clé (vide si aucune)", "Frase de paso de la clave (vacía si no hay)"],
        "server.showPassphrase": ["显示口令", "顯示口令", "Show passphrase", "パスフレーズを表示", "패스프레이즈 표시", "Passphrase anzeigen", "Afficher la phrase secrète", "Mostrar frase de paso"],
        "server.hidePassphrase": ["隐藏口令", "隱藏口令", "Hide passphrase", "パスフレーズを隠す", "패스프레이즈 숨기기", "Passphrase ausblenden", "Masquer la phrase secrète", "Ocultar frase de paso"],

        "server.privateKeyParseFailed": ["私钥解析失败。", "私鑰解析失敗。", "Failed to parse the private key.", "秘密鍵の解析に失敗しました。", "개인 키 분석에 실패했습니다.", "Privatschlüssel konnte nicht gelesen werden.", "Échec de l’analyse de la clé privée.", "No se pudo analizar la clave privada."],

        // 部署页 / AI 聊天页基础词条（其余在分表）
        "deploy.deploy": ["一键部署", "一鍵部署", "Deploy", "デプロイ", "배포", "Bereitstellen", "Déployer", "Desplegar"],
        "deploy.viewNodes": ["查看节点", "查看節點", "View nodes", "ノードを表示", "노드 보기", "Knoten anzeigen", "Voir les nœuds", "Ver nodos"],
        "deploy.uninstall": ["卸载", "解除安裝", "Uninstall", "アンインストール", "제거", "Deinstallieren", "Désinstaller", "Desinstalar"],
        "deploy.protocol": ["协议", "協定", "Protocol", "プロトコル", "프로토콜", "Protokoll", "Protocole", "Protocolo"],
        "chat.placeholder": ["输入消息…", "輸入訊息…", "Type a message…", "メッセージを入力…", "메시지를 입력하세요…", "Nachricht eingeben…", "Saisissez un message…", "Escribe un mensaje…"],
        "chat.send": ["发送", "傳送", "Send", "送信", "보내기", "Senden", "Envoyer", "Enviar"],
        "chat.new": ["新聊天", "新聊天", "New chat", "新規チャット", "새 채팅", "Neuer Chat", "Nouveau chat", "Nuevo chat"]
    ]

    static func t(_ key: String, _ language: AppLanguage) -> String {
        let row = table[key] ?? tableDeploy[key] ?? tableChat[key]
            ?? tableAISettings[key] ?? tableServices[key] ?? tablePrivacy[key]
            ?? tableLog[key]
        guard let row else { return key }
        let index = AppLanguage.allCases.firstIndex(of: language) ?? 0
        return index < row.count ? row[index] : (row.first ?? key)
    }

    /// 当前界面语言（非 View 层错误/提示文案用，与 AppStorage 同键）
    static var currentLanguage: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "")
            ?? .zhHans
    }

    static func c(_ key: String) -> String { t(key, currentLanguage) }

    /// 带占位符文案：词条里用 %@ / %d，参数顺序与词条一致
    static func cf(_ key: String, _ args: CVarArg...) -> String {
        String(format: c(key), locale: Locale(identifier: currentLanguage.localeID),
               arguments: args)
    }

    static func tf(_ key: String, _ language: AppLanguage, _ args: CVarArg...) -> String {
        String(format: t(key, language), locale: Locale(identifier: language.localeID),
               arguments: args)
    }
}

// MARK: - 清理缓存

/// 可选择性清理的缓存分项；勾选哪项只删哪项。
enum CacheCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case attachments
    case backdrop
    case urlCache
    case temporary

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .attachments: return "cache.attachments"
        case .backdrop: return "cache.backdrop"
        case .urlCache: return "cache.url"
        case .temporary: return "cache.temp"
        }
    }

    func bytes(in breakdown: CacheBreakdown) -> Int64 {
        switch self {
        case .attachments: return breakdown.attachments
        case .backdrop: return breakdown.backdrop
        case .urlCache: return breakdown.urlCache
        case .temporary: return breakdown.temporary
        }
    }
}

struct CacheBreakdown {
    var attachments: Int64 = 0
    var backdrop: Int64 = 0
    var urlCache: Int64 = 0
    var temporary: Int64 = 0
    var total: Int64 { attachments + backdrop + urlCache + temporary }

    func selectedTotal(_ selection: Set<CacheCategory>) -> Int64 {
        selection.reduce(0) { $0 + $1.bytes(in: self) }
    }
}

struct CacheClearResult {
    var freedBytes: Int64
    var skippedFiles: Int
}

enum CacheManager {
    private static var aiWorkspaceURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWorkspace", isDirectory: true)
    }

    static func measure() -> CacheBreakdown {
        CacheBreakdown(
            attachments: directorySize(aiWorkspaceURL),
            backdrop: BackdropImageCache.shared.estimatedBytes,
            urlCache: Int64(URLCache.shared.currentDiskUsage + URLCache.shared.currentMemoryUsage),
            temporary: directorySize(FileManager.default.temporaryDirectory)
        )
    }

    /// 真删所选项：AIWorkspace 内容 / 临时目录内容 / URLCache / 背景图内存缓存，
    /// 勾选哪项只删哪项，未勾选的不动。
    /// 不碰服务器/聊天记录文字/技能/记忆库/UserDefaults/Keychain。
    /// 释放量 = 所选项清理前占用 − 清理后占用（背景图随后重绘会重新生成少量缓存，
    /// 故释放量按清理当刻实测，不承诺长期保持）。
    static func clear(_ selection: Set<CacheCategory>) -> CacheClearResult {
        guard !selection.isEmpty else {
            return CacheClearResult(freedBytes: 0, skippedFiles: 0)
        }
        let before = measure()
        var skipped = 0
        if selection.contains(.attachments) {
            skipped += removeContents(of: aiWorkspaceURL)
        }
        if selection.contains(.temporary) {
            skipped += removeContents(of: FileManager.default.temporaryDirectory)
        }
        if selection.contains(.urlCache) {
            URLCache.shared.removeAllCachedResponses()
        }
        if selection.contains(.backdrop) {
            BackdropImageCache.shared.clear()
        }
        let after = measure()
        let freed = before.selectedTotal(selection) - after.selectedTotal(selection)
        return CacheClearResult(freedBytes: max(0, freed),
                                skippedFiles: skipped)
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    /// 删目录内容、保留目录本身；删不掉（占用中）计数返回。
    private static func removeContents(of url: URL) -> Int {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        else { return 0 }
        var skipped = 0
        for item in items {
            do { try fm.removeItem(at: item) } catch { skipped += 1 }
        }
        return skipped
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - 面容解锁（LocalAuthentication）

enum BiometricAuth {
    /// 开关可用性：无面容硬件 / 未录入 / 未设设备密码时不可开并给出原因键。
    /// 面容被锁定（lockout）时仍可开，验证走设备密码兜底。
    static func availability() -> (available: Bool, reasonKey: String?) {
        let context = LAContext()
        var error: NSError?
        let canEvaluate = context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &error)
        if context.biometryType != .faceID {
            return (false, "faceID.unavailable")
        }
        if !canEvaluate, let code = (error as? LAError)?.code {
            switch code {
            case .biometryNotEnrolled:
                return (false, "faceID.notEnrolled")
            case .passcodeNotSet:
                return (false, "faceID.noPasscode")
            case .biometryLockout:
                return (true, nil) // 可用设备密码兜底
            default:
                return (false, "faceID.unavailable")
            }
        }
        return (true, nil)
    }

    /// deviceOwnerAuthentication：面容失败/锁定后系统自动给设备密码兜底。
    /// 返回 nil 表示成功，否则返回错误文案键。
    static func authenticate(reason: String, context: LAContext = LAContext()) async -> String? {
        context.localizedFallbackTitle = nil // 用系统默认「输入密码」兜底入口
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: reason)
            return ok ? nil : "auth.failed"
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                return "auth.cancelled"
            case .biometryLockout:
                return "auth.lockout"
            case .biometryNotEnrolled:
                return "faceID.notEnrolled"
            case .passcodeNotSet:
                return "faceID.noPasscode"
            case .biometryNotAvailable:
                return "faceID.unavailable"
            default:
                return "auth.failed"
            }
        } catch {
            return "auth.failed"
        }
    }
}

/// 锁定状态机：启动即锁（若开启）；切后台超过 30 秒回前台再锁。
/// 只认 .background 计时——面容/密码弹窗只触发 .inactive，不会误锁死循环。
///
/// 提速（Wen 反馈进入后反应慢）：①init 即预热 LAContext（canEvaluate 唤醒
/// 生物识别守护进程，首次 evaluate 不再冷启动）；②验证由场景变 active /
/// 根视图 onAppear 立即触发，不等锁定页 .task（那要等首帧渲染完才跑，
/// 还和服务器列表/背景图渲染抢主线程）；③首次解锁前根视图不渲染内容页，
/// 首帧只有锁定页，弹窗不排队；④遮罩/解锁无动画，成功立即进。
/// 安全不降级：不用 allowableReuseDuration 复用旧验证，每次都真验证。
@MainActor
final class AppLockManager: ObservableObject {
    @Published private(set) var isLocked: Bool
    @Published private(set) var isAuthenticating = false
    /// 本次进程是否已成功解锁过（或未开启锁定）：首次解锁前不渲染内容页提速，
    /// 之后再锁保持内容页挂载，不丢导航/聊天状态。
    @Published private(set) var hasEnteredContent: Bool
    @Published var errorKey: String?

    private var backgroundedAt: Date?
    /// 预热好的 context，解锁直接用；每次验证后换新，避免状态残留。
    private var prewarmedContext = LAContext()
    static let relockInterval: TimeInterval = 30

    var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "faceIDLockEnabled")
    }

    init() {
        let enabled = UserDefaults.standard.bool(forKey: "faceIDLockEnabled")
        isLocked = enabled
        hasEnteredContent = !enabled
        if enabled { prewarm() }
    }

    /// 唤醒生物识别守护进程：canEvaluate 本身不弹窗，只做可用性查询+预热。
    private func prewarm() {
        var error: NSError?
        _ = prewarmedContext.canEvaluatePolicy(
            .deviceOwnerAuthentication, error: &error)
    }

    private var storedLanguage: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "")
            ?? .zhHans
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            if isEnabled, !isLocked {
                backgroundedAt = Date()
            }
        case .active:
            if isEnabled, !isLocked, let since = backgroundedAt {
                backgroundedAt = nil
                if Date().timeIntervalSince(since) > Self.relockInterval {
                    errorKey = nil
                    isLocked = true
                }
            }
            // 变 active 的同一拍就发起验证，不等锁定页出现/首帧渲染
            if isLocked { startUnlock() }
        default:
            break // .inactive（弹窗/下拉通知）不计时、不锁定
        }
    }

    /// 立即发起解锁（去重：正在验证/未锁定时直接返回）。根视图 onAppear 与
    /// scenePhase 变 active 都调这里，谁先到谁触发，锁定页 .task 只作兜底。
    func startUnlock() {
        // 未 active 时调 evaluate 会被系统取消（appCancel），等变 active 再触发
        guard isLocked, !isAuthenticating,
              UIApplication.shared.applicationState == .active else { return }
        Task { await unlock(language: storedLanguage) }
    }

    func unlock(language: AppLanguage) async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        errorKey = nil
        let context = prewarmedContext
        let failure = await BiometricAuth.authenticate(
            reason: L10n.t("faceID.reasonUnlock", language), context: context)
        // 用过的 context 换新并预热，下次再锁时同样快
        prewarmedContext = LAContext()
        prewarm()
        isAuthenticating = false
        if let failure {
            errorKey = failure
        } else {
            backgroundedAt = nil
            hasEnteredContent = true
            // 无动画立即解锁（遮罩 transition 已去掉，这里再关隐式动画）
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { isLocked = false }
        }
    }
}

/// 全屏锁定页（NatSSHApp 层 overlay，盖住全部内容）。
struct AppLockView: View {
    @ObservedObject var lockManager: AppLockManager
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans

    var body: some View {
        ZStack {
            GlassTheme.barSurface.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "faceid")
                    .font(.system(size: 56))
                    .foregroundStyle(GlassTheme.accent)
                Text(L10n.t("lock.title", language))
                    .font(.title2.bold())
                Text(L10n.t("lock.subtitle", language))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(GlassTheme.readableSecondary)
                if let errorKey = lockManager.errorKey {
                    Text(L10n.t(errorKey, language))
                        .font(.footnote)
                        .foregroundStyle(GlassTheme.statusRed)
                        .multilineTextAlignment(.center)
                }
                Button {
                    Task { await lockManager.unlock(language: language) }
                } label: {
                    if lockManager.isAuthenticating {
                        ProgressView()
                    } else {
                        Text(L10n.t("lock.unlock", language))
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(GlassTheme.deployBlue)
                .disabled(lockManager.isAuthenticating)
                .padding(.top, 8)
            }
            .padding(24)
        }
        .task {
            // 出现即自动弹一次验证；失败停在锁定页，点按钮重试（密码兜底在系统弹窗内）
            await lockManager.unlock(language: language)
        }
    }
}

/// 切后台/非活跃时的隐私遮罩（防 App 切换器快照泄露），仅面容解锁开启时用。
struct AppPrivacyCover: View {
    var body: some View {
        ZStack {
            GlassTheme.barSurface.ignoresSafeArea()
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(GlassTheme.accent)
        }
    }
}

// MARK: - 设置页新增分区（通用 + 存储）

struct AppExtrasSettingsSections: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @AppStorage("faceIDLockEnabled") private var faceIDEnabled = false

    @State private var faceIDBusy = false
    @State private var faceIDMessageKey: String?

    @State private var breakdown: CacheBreakdown?
    @State private var cacheBusy = false
    @State private var showClearConfirm = false
    @State private var clearResult: CacheClearResult?
    /// 选择性清理勾选：默认勾选除临时目录外的项。临时目录含系统/
    /// 分享/导入在途文件，默认不勾，避免一键清掉正在用的临时文件；
    /// 用户仍可手动勾选清理。
    @State private var selectedCache: Set<CacheCategory> =
        Set(CacheCategory.allCases).subtracting([.temporary])

    var body: some View {
        GlassCard(title: L10n.t("settings.general", language), shadow: false,
                  collapseKey: "general", defaultExpanded: false) {
            // 语言行：长语言名放不下时改上下排，菜单不挤压标签
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Label(L10n.t("settings.language", language), systemImage: "globe")
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    languagePicker
                }
                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.t("settings.language", language), systemImage: "globe")
                        .fixedSize(horizontal: false, vertical: true)
                    languagePicker
                }
            }
            Text(L10n.t("settings.languageCoverage", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)

            GlassDivider()

            AdaptiveToggle(isOn: faceIDBinding) {
                Label(L10n.t("settings.faceID", language), systemImage: "faceid")
            }
            .disabled(faceIDBusy)
            Text(L10n.t("faceID.desc", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            if let faceIDMessageKey {
                Text(L10n.t(faceIDMessageKey, language))
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.statusRed)
            }
        }

        GlassCard(title: L10n.t("settings.storage", language), shadow: false,
                  collapseKey: "storage", defaultExpanded: false) {
            if let breakdown {
                VStack(alignment: .leading, spacing: 6) {
                cacheRow("cache.total", breakdown.total, bold: true)
                Text(L10n.t("cache.selectHint", language))
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
                ForEach(CacheCategory.allCases) { category in
                    cacheSelectRow(category, bytes: category.bytes(in: breakdown))
                }
                cacheRow("cache.selectedTotal",
                         breakdown.selectedTotal(selectedCache), bold: true)
                }
            } else {
                HStack {
                    Text(L10n.t("cache.total", language))
                    Spacer()
                    ProgressView()
                }
            }
            Text(L10n.t("cache.note", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            if let clearResult {
                Text(clearResultText(clearResult))
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.accent)
            }
            AdaptiveButtonPair {
                Button {
                    Task { await refreshBreakdown() }
                } label: {
                    Label(L10n.t("cache.refresh", language), systemImage: "arrow.clockwise")
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.glass)
                .disabled(cacheBusy)
            } second: {
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label(cacheBusy ? L10n.t("cache.clearing", language)
                                    : L10n.t("cache.clearSelected", language),
                          systemImage: "trash")
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.glass)
                .disabled(cacheBusy || selectedCache.isEmpty
                          || (breakdown?.selectedTotal(selectedCache) ?? 0) == 0)
            }
        }
        .confirmationDialog(
            L10n.t("cache.confirmTitle", language),
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button(L10n.t("cache.clearSelected", language), role: .destructive) {
                Task { await clearCache() }
            }
            Button(L10n.t("common.cancel", language), role: .cancel) {}
        } message: {
            Text(clearConfirmMessage)
        }
        .task { await refreshBreakdown() }
    }

    private var languagePicker: some View {
        Picker(L10n.t("settings.language", language), selection: $language) {
            ForEach(AppLanguage.allCases) { lang in
                Text(lang.displayName).tag(lang)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    // MARK: 面容开关（开/关都要先验证；不可用时不开并提示）

    private var faceIDBinding: Binding<Bool> {
        Binding(
            get: { faceIDEnabled },
            set: { wantOn in
                guard !faceIDBusy, wantOn != faceIDEnabled else { return }
                Task { await setFaceID(wantOn) }
            }
        )
    }

    @MainActor
    private func setFaceID(_ wantOn: Bool) async {
        faceIDMessageKey = nil
        if wantOn {
            let availability = BiometricAuth.availability()
            guard availability.available else {
                faceIDMessageKey = availability.reasonKey ?? "faceID.unavailable"
                return
            }
        }
        faceIDBusy = true
        let failure = await BiometricAuth.authenticate(
            reason: L10n.t(wantOn ? "faceID.reasonEnable" : "faceID.reasonDisable", language))
        faceIDBusy = false
        if let failure {
            faceIDMessageKey = failure
        } else {
            faceIDEnabled = wantOn
        }
    }

    // MARK: 缓存

    /// 勾选行：整行点按勾选/取消，右侧显示该项占用。
    private func cacheSelectRow(_ category: CacheCategory, bytes: Int64) -> some View {
        let checked = selectedCache.contains(category)
        return Button {
            if checked {
                selectedCache.remove(category)
            } else {
                selectedCache.insert(category)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(checked ? GlassTheme.accent
                                             : GlassTheme.readableSecondary)
                Text(L10n.t(category.titleKey, language))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(CacheManager.format(bytes))
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .layoutPriority(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(cacheBusy)
        .accessibilityLabel(L10n.t(category.titleKey, language))
        .accessibilityValue(checked ? "✓" : "—")
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
    }

    /// 确认框文案：列出所选项与所选占用，再接注意事项，只删勾选项名实一致。
    private var clearConfirmMessage: String {
        let names = CacheCategory.allCases
            .filter { selectedCache.contains($0) }
            .map { L10n.t($0.titleKey, language) }
            .joined(separator: "、")
        let size = CacheManager.format(breakdown?.selectedTotal(selectedCache) ?? 0)
        return "\(names)（\(size)）\n\(L10n.t("cache.note", language))"
    }

    private func cacheRow(_ key: String, _ bytes: Int64, bold: Bool = false) -> some View {
        HStack {
            Text(L10n.t(key, language))
                .fontWeight(bold ? .semibold : .regular)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(CacheManager.format(bytes))
                .foregroundStyle(GlassTheme.readableSecondary)
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.85)
                .layoutPriority(1)
        }
    }

    private func clearResultText(_ result: CacheClearResult) -> String {
        var text = "\(L10n.t("cache.cleared", language)) \(CacheManager.format(result.freedBytes))"
        if result.skippedFiles > 0 {
            text += " · \(result.skippedFiles) \(L10n.t("cache.skipped", language))"
        }
        return text
    }

    @MainActor
    private func refreshBreakdown() async {
        let measured = await Task.detached(priority: .utility) {
            CacheManager.measure()
        }.value
        breakdown = measured
    }

    @MainActor
    private func clearCache() async {
        let selection = selectedCache
        guard !selection.isEmpty else { return }
        cacheBusy = true
        clearResult = nil
        let result = await Task.detached(priority: .utility) {
            CacheManager.clear(selection)
        }.value
        clearResult = result
        cacheBusy = false
        await refreshBreakdown()
    }
}
