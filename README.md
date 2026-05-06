# redmine_dmsf_worlflow_maintenace_jobs

## 1. 概要

DMSF ワークフローは、ドキュメント（ファイルリビジョン）の **承認フロー** を管理する仕組み。
ワークフローを定義し、ファイルリビジョンに割り当て、複数ステップの承認プロセスを実行する。

---


## 2. メンテナンス運用のシナリオ

- 停滞しているフローや、担当者が削除（anonymous化）されたフローを一覧表示する。
- ユーザーが削除されて担当が `anonymous` になったものや、特定のユーザーから別のユーザーへ担当を引き継ぐ。
- 削除されたユーザーによる過去の承認記録を、別のユーザー名義に修復する。

---

## 3. メンテナンス用 Rake タスク

安全にメンテナンスを行うための Rake タスクが用意されている。

ファイル: [dmsf_workflow_maintenance.rake](./tasks/dmsf_workflow_maintenance.rake)

### 3.1 停滞・問題のあるフローのレポート (`report`)
7日以上（変更可）停滞しているフローや、担当者が削除（anonymous化）されたフローを一覧表示する。

*   **引数**:
    *   `days`: 停滞とみなす日数（デフォルト: 7）。
*   **動作**: 状態が「承認待ち」のリビジョンを走査し、アサインされているユーザーが「Anonymous」「非アクティブ」「指定日数以上経過」のいずれかに該当する場合に詳細を表示する。

```bash
bundle exec rake redmine:dmsf:workflow:report days=7 RAILS_ENV=production
```

### 3.2 担当者の再割り当て (`reassign`)
ユーザーが削除されて担当が `anonymous` になったものや、特定のユーザーから別のユーザーへ担当を引き継ぐ。

*   **引数**:
    *   `from_user_id`: 移行元のユーザーID（`anonymous` と指定すると匿名ユーザーが対象）。
    *   `to_user_id`: 新しく担当させるユーザーID。
*   **動作**:
    1.  実行中の割り当て (`DmsfWorkflowStepAssignment`) の `user_id` を更新。
    2.  ワークフロー定義（テンプレート）のステップ (`DmsfWorkflowStep`) の `user_id` を更新。

```bash
bundle exec rake redmine:dmsf:workflow:reassign from_user_id=anonymous to_user_id=<新ユーザーID> RAILS_ENV=production
```

### 3.3 承認履歴の修復 (`fix_history`)
削除されたユーザーによる過去の承認記録を、別のユーザー名義に修復する。

*   **引数**:
    *   `from_user_id`: 修復対象の実行者ID（通常は `anonymous`）。
    *   `to_user_id`: 正しい実行者として記録したいユーザーID。
    *   `revision_id`: (任意) 特定のリビジョンのみを対象とする場合に指定。
    *   `dry_run`: `1` を指定すると、実際の更新を行わずに対象となるアクションの一覧を表示する。
*   **動作**: 承認ステップのアクションログ (`DmsfWorkflowStepAction`) の実行者 ID を更新する。

```bash
# DRY RUN: 影響範囲を事前に確認（更新なし）
bundle exec rake redmine:dmsf:workflow:fix_history from_user_id=anonymous to_user_id=<新ユーザーID> dry_run=1 RAILS_ENV=production

# 本番実行
bundle exec rake redmine:dmsf:workflow:fix_history from_user_id=anonymous to_user_id=<新ユーザーID> RAILS_ENV=production
```

---

## 4. メンテナンス運用シナリオ

### シナリオ1: 停滞ワークフローのアテンション

1. `rake redmine:dmsf:workflow:report` で停滞しているリビジョンを一覧
2. 担当者が `anonymous` または非アクティブかを確認
3. 問題がなければ担当者にリマインドメール送信（または `dmsf_alert_approvals` タスクを実行）
4. 担当者に問題がある場合 → シナリオ2へ

### シナリオ2: ユーザー削除後の再割り当て

1. `rake redmine:dmsf:workflow:report` で `anonymous` に置換された箇所を特定
2. `rake redmine:dmsf:workflow:reassign` を実行して新ユーザーに変更
3. 新担当者にワークフローの存在を通知

### シナリオ3: 誤削除ユーザーの承認復旧

1. ユーザーを再作成（または代替ユーザーを決定）
2. `rake redmine:dmsf:workflow:fix_history ... dry_run=1` で影響範囲を確認
3. `rake redmine:dmsf:workflow:fix_history ...` を本番実行して承認者を更新
4. `dmsf_file_revisions.workflow = 2`（承認済み）が維持されていることを確認

> [!TIP]
> Rake タスクを使用することで、SQL を直接発行するよりも安全かつ確実に関連テーブル（定義と割り当ての両方など）を更新できる。

## 5. 使用方法

1. Redmine.Root/lib/tasksもししくは　plugins/redmine_dmsf/lib/tasks/に `dmsf_workflow_maintenance.rake`をコピーする

2. シナリオに従い、タスクを実行する

