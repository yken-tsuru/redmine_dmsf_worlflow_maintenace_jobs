# DMSF ワークフロー アーキテクチャ解析

メンテナンス作業のための技術ドキュメント

---

## 1. 概要

DMSF ワークフローは、ドキュメント（ファイルリビジョン）の **承認フロー** を管理する仕組み。
ワークフローを定義し、ファイルリビジョンに割り当て、複数ステップの承認プロセスを実行する。

---

## 2. データモデル（ER図）

```mermaid
erDiagram
    DmsfWorkflow ||--o{ DmsfWorkflowStep : "has_many"
    DmsfWorkflowStep ||--o{ DmsfWorkflowStepAssignment : "has_many"
    DmsfWorkflowStepAssignment ||--o{ DmsfWorkflowStepAction : "has_many"
    DmsfFileRevision }o--o| DmsfWorkflow : "belongs_to"
    DmsfFileRevision ||--o{ DmsfWorkflowStepAssignment : "has_many"
    User ||--o{ DmsfWorkflowStep : "承認者（テンプレート）"
    User ||--o{ DmsfWorkflowStepAssignment : "実行時の担当者"
    User ||--o{ DmsfWorkflowStepAction : "アクション実行者"

    DmsfWorkflow {
        int id PK
        string name "ワークフロー名"
        int project_id FK "NULLならグローバル"
        int status "0=ロック, 1=アクティブ"
        int author_id FK "作成者"
    }

    DmsfWorkflowStep {
        int id PK
        int dmsf_workflow_id FK
        int step "ステップ番号（1〜N）"
        int user_id FK "承認候補者"
        int operator "0=OR, 1=AND"
        string name "ステップ名（最大30文字）"
    }

    DmsfWorkflowStepAssignment {
        int id PK
        int dmsf_workflow_step_id FK
        int user_id FK "実行時の担当者"
        int dmsf_file_revision_id FK "対象リビジョン"
    }

    DmsfWorkflowStepAction {
        int id PK
        int dmsf_workflow_step_assignment_id FK
        int action "1=承認,2=却下,3=委任,4=割当,5=開始"
        text note "コメント"
        int author_id FK "アクション実行者"
    }

    DmsfFileRevision {
        int id PK
        int dmsf_workflow_id FK "割り当てワークフロー"
        int workflow "状態コード"
        int dmsf_workflow_assigned_by_user_id FK
        datetime dmsf_workflow_assigned_at
        int dmsf_workflow_started_by_user_id FK
        datetime dmsf_workflow_started_at
    }
```

---

## 3. テーブル詳細

### 3.1 `dmsf_workflows` — ワークフロー定義（テンプレート）

| カラム | 型 | 説明 |
|--------|------|------|
| `id` | int | 主キー |
| `name` | string | ワークフロー名（ユニーク制約あり） |
| `project_id` | int/NULL | 所属プロジェクト。NULLの場合はグローバル |
| `status` | int | `0` = ロック, `1` = アクティブ |
| `author_id` | int | 作成者のユーザーID |

### 3.2 `dmsf_workflow_steps` — ステップ定義（テンプレート）

| カラム | 型 | 説明 |
|--------|------|------|
| `id` | int | 主キー |
| `dmsf_workflow_id` | int | 所属ワークフロー |
| `step` | int | ステップ番号（1始まり、昇順に処理） |
| `user_id` | int | 承認候補者 |
| `operator` | int | `0` = OR（誰か1人で可）, `1` = AND（全員必要） |
| `name` | string | ステップの表示名（最大30文字） |

> [!IMPORTANT]
> 同一ステップ番号に複数ユーザーを登録可能。`operator` で AND/OR を制御する。

### 3.3 `dmsf_workflow_step_assignments` — 実行時の割り当て

| カラム | 型 | 説明 |
|--------|------|------|
| `id` | int | 主キー |
| `dmsf_workflow_step_id` | int | 元のステップ定義 |
| `user_id` | int | **実行時の担当者**（委任で変更される） |
| `dmsf_file_revision_id` | int | 対象のファイルリビジョン |

> [!WARNING]
> **ユーザー削除時に最も影響を受けるテーブル。** 進行中ワークフローの担当者がここに記録される。

### 3.4 `dmsf_workflow_step_actions` — 実行されたアクション

| カラム | 型 | 説明 |
|--------|------|------|
| `id` | int | 主キー |
| `dmsf_workflow_step_assignment_id` | int | 対象の割り当て |
| `action` | int | アクション種別（下記参照） |
| `note` | text | コメント（承認時は任意、却下時は必須） |
| `author_id` | int | 実行者 |
| `created_at` | datetime | 実行日時 |

**アクション種別:**

| 値 | 定数 | 意味 |
|----|------|------|
| 1 | `ACTION_APPROVE` | 承認 |
| 2 | `ACTION_REJECT` | 却下 |
| 3 | `ACTION_DELEGATE` | 委任（他ユーザーへ） |
| 4 | `ACTION_ASSIGN` | 割り当て |
| 5 | `ACTION_START` | 開始 |

---

## 4. 状態遷移

### 4.1 ワークフローの状態（`dmsf_file_revisions.workflow`）

```mermaid
stateDiagram-v2
    [*] --> 割り当て済: ワークフロー割り当て
    割り当て済 --> 承認待ち: ワークフロー開始
    承認待ち --> 承認済み: 全ステップ承認完了
    承認待ち --> 却下: いずれかのステップで却下
    承認済み --> 廃止: obsolete操作
    却下 --> 承認待ち: 再割り当て・再開始
    割り当て済 --> [*]: リセット
```

| 状態値 | 定数 | 意味 |
|--------|------|------|
| 1 | `STATE_WAITING_FOR_APPROVAL` | 承認待ち |
| 2 | `STATE_APPROVED` | 承認済み |
| 3 | `STATE_ASSIGNED` | 割り当て済み（未開始） |
| 4 | `STATE_REJECTED` | 却下 |
| 5 | `STATE_OBSOLETE` | 廃止 |

### 4.2 承認フローの処理順序

1. **ワークフロー割り当て**: `revision.set_workflow(wf_id, 'assign')` → 状態 = `ASSIGNED`
2. **ステップ割り当て**: `revision.assign_workflow(wf_id)` → 全ステップの `DmsfWorkflowStepAssignment` を作成
3. **ワークフロー開始**: `revision.set_workflow(wf_id, 'start')` → 状態 = `WAITING_FOR_APPROVAL`
4. **各ステップの承認/却下**: `DmsfWorkflowStepAction` が作成される
5. **完了判定**: `workflow.try_finish?(revision, action, user_id)` で全ステップ完了を確認

---

## 5. テンプレートと実行時インスタンスの関係

```
【テンプレート（定義）】              【実行時（リビジョンごと）】
DmsfWorkflow                    DmsfFileRevision
  └─ DmsfWorkflowStep              .dmsf_workflow_id → ワークフロー参照
       .user_id（候補者）             .workflow（状態値）
       .step（番号）            
       .operator（AND/OR）      DmsfWorkflowStepAssignment
                                     .dmsf_workflow_step_id → ステップ参照
                                     .user_id（実行時担当者、委任で変更可）
                                     .dmsf_file_revision_id → 対象リビジョン
                                         └─ DmsfWorkflowStepAction
                                              .action（承認/却下/委任）
                                              .author_id（実行者）
```

> [!IMPORTANT]
> `DmsfWorkflowStep.user_id` はテンプレートの承認候補者。
> `DmsfWorkflowStepAssignment.user_id` は実行時の実際の担当者。
> ワークフロー開始時にステップの `user_id` がアサインメントにコピーされるが、
> 委任（delegate）により `Assignment.user_id` は変更される可能性がある。

---

## 6. ユーザー削除時の影響

### 6.1 現在の `UserPatch` の動作

ソース: [user_patch.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/lib/redmine_dmsf/patches/user_patch.rb)

ユーザー削除（`before_destroy`）時に `remove_dmsf_references` が実行され、**すべての参照が `User.anonymous` に置換**される:

| 対象テーブル | カラム | 影響 |
|------------|--------|------|
| `dmsf_workflow_steps` | `user_id` | テンプレートの承認候補者 → anonymous |
| `dmsf_workflow_step_assignments` | `user_id` | 実行時の担当者 → anonymous |
| `dmsf_workflow_step_actions` | `author_id` | アクション実行者 → anonymous |
| `dmsf_workflows` | `author_id` | ワークフロー作成者 → anonymous |
| `dmsf_file_revisions` | `dmsf_workflow_assigned_by_user_id` | 割り当て実行者 → anonymous |
| `dmsf_file_revisions` | `dmsf_workflow_started_by_user_id` | 開始実行者 → anonymous |

> [!CAUTION]
> **`User.anonymous` に置換されると、そのユーザーは承認権限を持たないため、進行中のワークフローは実質的に停滞する。**
> 承認済みアクションの `author_id` も anonymous に変わるため、「誰が承認したか」の監査情報が失われる。

---

## 7. メンテナンス用SQLクエリ

### 7.1 停滞中のワークフローを検出する

「承認待ち」状態で、担当者が anonymous または非アクティブなユーザーのリビジョンを検出:

```sql
-- 承認待ち状態のリビジョンで、現在のステップの担当者に問題があるもの
SELECT
  r.id AS revision_id,
  f.id AS file_id,
  r.name AS filename,
  w.name AS workflow_name,
  p.name AS project_name,
  sa.id AS assignment_id,
  sa.user_id AS assignee_id,
  u.login AS assignee_login,
  u.status AS user_status,
  r.dmsf_workflow_started_at,
  -- 停滞日数
  EXTRACT(DAY FROM NOW() - r.dmsf_workflow_started_at) AS days_since_start
FROM dmsf_file_revisions r
JOIN dmsf_files f ON f.id = r.dmsf_file_id
JOIN projects p ON p.id = f.project_id
JOIN dmsf_workflows w ON w.id = r.dmsf_workflow_id
JOIN dmsf_workflow_steps ws ON ws.dmsf_workflow_id = w.id
JOIN dmsf_workflow_step_assignments sa ON sa.dmsf_workflow_step_id = ws.id
  AND sa.dmsf_file_revision_id = r.id
JOIN users u ON u.id = sa.user_id
WHERE r.workflow = 1  -- STATE_WAITING_FOR_APPROVAL
  AND r.deleted = 0
  AND NOT EXISTS (
    -- まだアクションが実行されていない割り当て
    SELECT 1 FROM dmsf_workflow_step_actions act
    WHERE act.dmsf_workflow_step_assignment_id = sa.id
      AND act.action IN (1, 2)  -- 承認 or 却下
  )
  AND (
    u.status != 1  -- ユーザーが非アクティブ
    OR u.type = 'AnonymousUser'  -- anonymous に置換済み
  )
ORDER BY days_since_start DESC;
```

### 7.2 一定期間以上停滞しているワークフローを検出

```sql
-- 開始から N日以上経過し、まだ承認待ちのリビジョン
SELECT
  r.id AS revision_id,
  r.name AS filename,
  w.name AS workflow_name,
  p.name AS project_name,
  r.dmsf_workflow_started_at,
  EXTRACT(DAY FROM NOW() - r.dmsf_workflow_started_at) AS days_stalled
FROM dmsf_file_revisions r
JOIN dmsf_files f ON f.id = r.dmsf_file_id
JOIN projects p ON p.id = f.project_id
JOIN dmsf_workflows w ON w.id = r.dmsf_workflow_id
WHERE r.workflow = 1  -- 承認待ち
  AND r.deleted = 0
  AND r.dmsf_workflow_started_at < NOW() - INTERVAL '7 days'  -- 7日以上停滞
ORDER BY days_stalled DESC;
```

### 7.3 ユーザー削除後の再割り当て

**ステップ1: anonymous に置換された割り当てを特定**

```sql
-- テンプレート（ワークフローステップ）で anonymous になっているもの
SELECT ws.id, ws.dmsf_workflow_id, w.name AS workflow_name,
       ws.step, ws.user_id
FROM dmsf_workflow_steps ws
JOIN dmsf_workflows w ON w.id = ws.dmsf_workflow_id
JOIN users u ON u.id = ws.user_id
WHERE u.type = 'AnonymousUser';

-- 実行時割り当てで anonymous になっているもの
SELECT sa.id, sa.user_id, sa.dmsf_file_revision_id,
       r.name AS filename, w.name AS workflow_name
FROM dmsf_workflow_step_assignments sa
JOIN dmsf_workflow_steps ws ON ws.id = sa.dmsf_workflow_step_id
JOIN dmsf_workflows w ON w.id = ws.dmsf_workflow_id
JOIN dmsf_file_revisions r ON r.id = sa.dmsf_file_revision_id
JOIN users u ON u.id = sa.user_id
WHERE u.type = 'AnonymousUser'
  AND r.workflow = 1;  -- 進行中のもの
```

**ステップ2: 新しいユーザーに再割り当て**

```sql
-- テンプレートのステップを新しいユーザーに変更
UPDATE dmsf_workflow_steps
SET user_id = <新ユーザーID>
WHERE id = <対象ステップID>;

-- 進行中ワークフローの割り当てを新しいユーザーに変更
UPDATE dmsf_workflow_step_assignments
SET user_id = <新ユーザーID>
WHERE id = <対象アサインメントID>;
```

### 7.4 承認済みワークフローの承認者復旧

> [!CAUTION]
> この操作は監査ログの整合性に影響する。実施前にバックアップを取ること。

**ステップ1: 影響を受けた承認アクションを特定**

```sql
-- anonymous が author になっている承認アクション
SELECT
  act.id AS action_id,
  act.action,
  CASE act.action
    WHEN 1 THEN '承認'
    WHEN 2 THEN '却下'
    WHEN 3 THEN '委任'
    WHEN 4 THEN '割当'
    WHEN 5 THEN '開始'
  END AS action_type,
  act.author_id,
  act.created_at,
  sa.dmsf_file_revision_id,
  r.name AS filename,
  w.name AS workflow_name
FROM dmsf_workflow_step_actions act
JOIN dmsf_workflow_step_assignments sa ON sa.id = act.dmsf_workflow_step_assignment_id
JOIN dmsf_workflow_steps ws ON ws.id = sa.dmsf_workflow_step_id
JOIN dmsf_workflows w ON w.id = ws.dmsf_workflow_id
JOIN dmsf_file_revisions r ON r.id = sa.dmsf_file_revision_id
JOIN users u ON u.id = act.author_id
WHERE u.type = 'AnonymousUser'
  AND act.action = 1;  -- 承認アクションのみ
```

**ステップ2: 承認者を復旧（再登録したユーザーまたは代理ユーザーを指定）**

```sql
-- 承認アクションの author_id を復旧
UPDATE dmsf_workflow_step_actions
SET author_id = <復旧ユーザーID>
WHERE id = <対象アクションID>;

-- 割り当ての user_id も復旧
UPDATE dmsf_workflow_step_assignments
SET user_id = <復旧ユーザーID>
WHERE id = <対象アサインメントID>;
```

**ステップ3: リビジョンの状態が正しいか確認**

```sql
-- 承認済み状態であることを確認
SELECT id, name, workflow, dmsf_workflow_id
FROM dmsf_file_revisions
WHERE id = <対象リビジョンID>;
-- workflow = 2 なら承認済みのまま → OK
```

---

---

## 8. メンテナンス用 Rake タスク

直接 SQL を操作する代わりに、安全にメンテナンスを行うための Rake タスクが用意されている。
ファイル: [dmsf_workflow_maintenance.rake](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/lib/tasks/dmsf_workflow_maintenance.rake)

### 8.1 停滞・問題のあるフローのレポート
7日以上（変更可）停滞しているフローや、担当者が削除（anonymous化）されたフローを一覧表示する。
```bash
bundle exec rake redmine:dmsf:workflow:report days=7 RAILS_ENV=production
```

### 8.2 担当者の再割り当て
ユーザーが削除されて担当が `anonymous` になったものや、特定のユーザーから別のユーザーへ担当を引き継ぐ。
```bash
bundle exec rake redmine:dmsf:workflow:reassign from_user_id=anonymous to_user_id=<新ユーザーID> RAILS_ENV=production
```

### 8.3 承認履歴の修復（DRY RUN 対応）
削除されたユーザーによる過去の承認記録を、別のユーザー名義に修復する。
```bash
# DRY RUN: 影響範囲を事前に確認（更新なし）
bundle exec rake redmine:dmsf:workflow:fix_history from_user_id=anonymous to_user_id=<新ユーザーID> dry_run=1 RAILS_ENV=production

# 本番実行
bundle exec rake redmine:dmsf:workflow:fix_history from_user_id=anonymous to_user_id=<新ユーザーID> RAILS_ENV=production
```

---

## 9. 次ステップの決定ロジック

ソース: [dmsf_workflow.rb#next_assignments](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_workflow.rb#L135-L180)

```mermaid
flowchart TD
    A["ステップ一覧を昇順で取得"] --> B{"ステップ i のアクションを確認"}
    B -->|承認アクションあり| C{"同じステップに AND オペレータの<br/>未完了割り当てがあるか？"}
    C -->|ある| D["ステップ未完了 → 残りの AND 割り当てを返す"]
    C -->|ない| E["ステップ完了 → 次のステップへ"]
    B -->|却下アクションあり| F["空配列を返す（ワークフロー停止）"]
    B -->|アクションなし| G["このステップの未処理割り当てを返す"]
    E --> B
    G --> H["結果を返す"]
```

**ポイント:**
- ステップは `step` 番号の昇順に処理される
- OR: 同一ステップの誰か1人が承認すればステップ完了
- AND: 同一ステップの全員が承認しないとステップ未完了
- 却下が1つでもあれば即座にワークフロー全体が停止

---

## 10. ファイルマップ

| ファイル | 機能概要 |
|---------|---------|
| [dmsf_workflow.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_workflow.rb) | ワークフロー定義モデル（状態管理・次ステップ判定・完了判定） |
| [dmsf_workflow_step.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_workflow_step.rb) | ステップ定義モデル（承認者・AND/OR演算子） |
| [dmsf_workflow_step_assignment.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_workflow_step_assignment.rb) | 実行時の承認者割り当て（リビジョンごと） |
| [dmsf_workflow_step_action.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_workflow_step_action.rb) | 実行されたアクション（承認/却下/委任等） |
| [dmsf_file_revision.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_file_revision.rb) | ファイルリビジョンモデル（ワークフロー状態を保持） |
| [dmsf_workflows_controller.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/controllers/dmsf_workflows_controller.rb) | ワークフローの CRUD・承認操作の UI コントローラー |
| [dmsf_workflows_helper.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/helpers/dmsf_workflows_helper.rb) | ビュー用ヘルパー（ドロップダウン生成等） |
| [dmsf_mailer.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/models/dmsf_mailer.rb) | ワークフロー通知メール送信 |
| [user_patch.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/lib/redmine_dmsf/patches/user_patch.rb) | ユーザー削除時のDMSF参照をanonymousに置換 |
| [dmsf_workflow_name_validator.rb](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/app/validators/dmsf_workflow_name_validator.rb) | ワークフロー名のユニーク制約バリデーション |
| [dmsf_workflow_maintenance.rake](file:///home/nebula/redmine-dmsf/plugins/redmine_dmsf/lib/tasks/dmsf_workflow_maintenance.rake) | メンテナンス用 Rake タスク（停滞検知・再割当・履歴修復） |

---

## 11. メンテナンス運用シナリオまとめ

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

