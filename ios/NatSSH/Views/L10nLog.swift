import Foundation

// 全局语言适配分表：每行 8 列 zhHans, zhHant, en, ja, ko, de, fr, es
// App 日志（applog.）：分类/级别/操作/设置页查看导出清空。

extension L10n {
    static let tableLog: [String: [String]] = [
        "applog.title": ["日志", "日誌", "Logs", "ログ", "로그", "Protokolle", "Journaux", "Registros"],
        "applog.desc": [
            "只记录时间、操作、服务器名、成败、错误码、耗时与版本，已脱敏。不记录密码、Key、节点链接、命令原文与聊天内容。最近 500 条。",
            "只記錄時間、操作、伺服器名、成敗、錯誤碼、耗時與版本，已脫敏。不記錄密碼、Key、節點連結、命令原文與聊天內容。最近 500 條。",
            "Records only time, operation, server name, success/failure, error code, duration and version, redacted. No passwords, keys, node links, command text or chat content. Last 500 entries.",
            "時刻、操作、サーバー名、成否、エラーコード、所要時間、バージョンのみをマスクして記録します。パスワード、Key、ノードリンク、コマンド原文、チャット内容は記録しません。直近500件。",
            "시간, 작업, 서버 이름, 성공/실패, 오류 코드, 소요 시간, 버전만 가려서 기록합니다. 비밀번호, Key, 노드 링크, 명령 원문, 채팅 내용은 기록하지 않습니다. 최근 500개.",
            "Zeichnet nur Zeit, Aktion, Servername, Erfolg/Fehler, Fehlercode, Dauer und Version maskiert auf. Keine Passwörter, Keys, Knoten-Links, Befehlstexte oder Chatinhalte. Letzte 500 Einträge.",
            "N’enregistre que l’heure, l’opération, le nom du serveur, le résultat, le code d’erreur, la durée et la version, masqués. Ni mots de passe, clés, liens de nœuds, commandes ni chats. 500 dernières entrées.",
            "Registra solo hora, operación, nombre del servidor, resultado, código de error, duración y versión, con datos ocultos. Sin contraseñas, claves, enlaces de nodos, comandos ni chats. Últimas 500 entradas."
        ],
        "applog.view": ["查看日志", "查看日誌", "View logs", "ログを見る", "로그 보기", "Protokolle ansehen", "Voir les journaux", "Ver registros"],
        "applog.count": ["共 %d 条", "共 %d 條", "%d entries", "%d 件", "%d개", "%d Einträge", "%d entrées", "%d entradas"],
        "applog.empty": ["暂无日志", "暫無日誌", "No logs yet", "ログはまだありません", "아직 로그가 없습니다", "Noch keine Protokolle", "Aucun journal pour le moment", "Aún no hay registros"],
        "applog.export": ["导出日志", "匯出日誌", "Export logs", "ログを書き出す", "로그 내보내기", "Protokolle exportieren", "Exporter les journaux", "Exportar registros"],
        "applog.clear": ["清空日志", "清空日誌", "Clear logs", "ログを消去", "로그 지우기", "Protokolle löschen", "Effacer les journaux", "Borrar registros"],
        "applog.clearConfirmTitle": ["清空全部日志？", "清空全部日誌？", "Clear all logs?", "すべてのログを消去しますか？", "모든 로그를 지울까요?", "Alle Protokolle löschen?", "Effacer tous les journaux ?", "¿Borrar todos los registros?"],
        "applog.clearConfirmMessage": [
            "清空后无法恢复，不影响服务器、聊天与设置。",
            "清空後無法還原，不影響伺服器、聊天與設定。",
            "This cannot be undone. Servers, chats and settings are unaffected.",
            "取り消しできません。サーバー、チャット、設定には影響しません。",
            "되돌릴 수 없습니다. 서버, 채팅, 설정에는 영향이 없습니다.",
            "Nicht rückgängig zu machen. Server, Chats und Einstellungen bleiben unberührt.",
            "Irréversible. Serveurs, chats et réglages ne sont pas affectés.",
            "No se puede deshacer. Servidores, chats y ajustes no se ven afectados."
        ],
        "applog.filterAll": ["全部", "全部", "All", "すべて", "전체", "Alle", "Tout", "Todo"],
        "applog.server": ["服务器", "伺服器", "Server", "サーバー", "서버", "Server", "Serveur", "Servidor"],
        "applog.success": ["成功", "成功", "Success", "成功", "성공", "Erfolg", "Réussite", "Éxito"],
        "applog.failure": ["失败", "失敗", "Failed", "失敗", "실패", "Fehlgeschlagen", "Échec", "Error"],
        "applog.errorCode": ["错误码", "錯誤碼", "Error code", "エラーコード", "오류 코드", "Fehlercode", "Code d’erreur", "Código de error"],
        "applog.exportHeader": [
            "NatSSH 日志（已脱敏：无密码/Key/节点链接/命令原文/聊天内容）",
            "NatSSH 日誌（已脫敏：無密碼/Key/節點連結/命令原文/聊天內容）",
            "NatSSH logs (redacted: no passwords/keys/node links/command text/chat content)",
            "NatSSH ログ（マスク済み：パスワード/Key/ノードリンク/コマンド原文/チャット内容なし）",
            "NatSSH 로그(가려짐: 비밀번호/Key/노드 링크/명령 원문/채팅 내용 없음)",
            "NatSSH-Protokolle (maskiert: keine Passwörter/Keys/Knoten-Links/Befehlstexte/Chatinhalte)",
            "Journaux NatSSH (masqués : ni mots de passe/clés/liens de nœuds/commandes/chats)",
            "Registros de NatSSH (ocultos: sin contraseñas/claves/enlaces de nodos/comandos/chats)"
        ],
        "backup.m.applog": ["App 日志（脱敏记录）", "App 日誌（脫敏記錄）", "App logs (redacted)", "アプリログ（マスク済み）", "앱 로그(가려진 기록)", "App-Protokolle (maskiert)", "Journaux de l’app (masqués)", "Registros de la app (ocultos)"],

        "applog.cat.ssh": ["SSH/部署", "SSH/部署", "SSH/Deploy", "SSH/デプロイ", "SSH/배포", "SSH/Bereitstellung", "SSH/Déploiement", "SSH/Despliegue"],
        "applog.cat.ai": ["AI/MCP", "AI/MCP", "AI/MCP", "AI/MCP", "AI/MCP", "AI/MCP", "IA/MCP", "IA/MCP"],
        "applog.cat.backup": ["备份/导入", "備份/匯入", "Backup/Import", "バックアップ/インポート", "백업/가져오기", "Sicherung/Import", "Sauvegarde/Import", "Copia/Importación"],
        "applog.cat.app": ["App 异常", "App 異常", "App issues", "アプリ異常", "앱 이상", "App-Probleme", "Problèmes de l’app", "Problemas de la app"],

        "applog.level.info": ["信息", "資訊", "Info", "情報", "정보", "Info", "Info", "Info"],
        "applog.level.warning": ["警告", "警告", "Warning", "警告", "경고", "Warnung", "Avertissement", "Aviso"],
        "applog.level.error": ["错误", "錯誤", "Error", "エラー", "오류", "Fehler", "Erreur", "Error"],

        "applog.op.ssh.execute": ["SSH 执行命令", "SSH 執行命令", "SSH command", "SSH コマンド実行", "SSH 명령 실행", "SSH-Befehl", "Commande SSH", "Comando SSH"],
        "applog.op.ssh.status": ["服务器状态探测", "伺服器狀態探測", "Server status probe", "サーバー状態確認", "서버 상태 확인", "Serverstatus-Abfrage", "Sonde d’état du serveur", "Sonda de estado del servidor"],
        "applog.op.ssh.terminal": ["SSH 终端连接", "SSH 終端連線", "SSH terminal", "SSH ターミナル接続", "SSH 터미널 연결", "SSH-Terminal", "Terminal SSH", "Terminal SSH"],
        "applog.op.ai.chat": ["AI 聊天请求", "AI 聊天請求", "AI chat request", "AI チャットリクエスト", "AI 채팅 요청", "AI-Chat-Anfrage", "Requête de chat IA", "Solicitud de chat IA"],
        "applog.op.ai.models": ["同步模型列表", "同步模型清單", "Sync model list", "モデルリスト同期", "모델 목록 동기화", "Modellliste synchronisieren", "Synchroniser les modèles", "Sincronizar modelos"],
        "applog.op.ai.mcpList": ["MCP 拉取工具", "MCP 拉取工具", "MCP list tools", "MCP ツール取得", "MCP 도구 가져오기", "MCP-Tools laden", "Outils MCP", "Herramientas MCP"],
        "applog.op.ai.mcpCall": ["MCP 调用工具", "MCP 呼叫工具", "MCP tool call", "MCP ツール呼び出し", "MCP 도구 호출", "MCP-Tool-Aufruf", "Appel d’outil MCP", "Llamada a herramienta MCP"],
        "applog.op.backup.export": ["导出备份", "匯出備份", "Export backup", "バックアップ書き出し", "백업 내보내기", "Sicherung exportieren", "Exporter la sauvegarde", "Exportar copia"],
        "applog.op.backup.importValidate": ["校验导入备份", "校驗匯入備份", "Validate backup import", "バックアップ検証", "백업 가져오기 검증", "Sicherungsimport prüfen", "Valider l’import", "Validar importación"],
        "applog.op.backup.import": ["导入备份", "匯入備份", "Import backup", "バックアップ読み込み", "백업 가져오기", "Sicherung importieren", "Importer la sauvegarde", "Importar copia"],
        "applog.op.app.launch": ["App 启动", "App 啟動", "App launch", "アプリ起動", "앱 실행", "App-Start", "Lancement de l’app", "Inicio de la app"],
        "applog.op.app.exception": ["App 异常", "App 異常", "App exception", "アプリ例外", "앱 예외", "App-Ausnahme", "Exception de l’app", "Excepción de la app"]
    ]
}
