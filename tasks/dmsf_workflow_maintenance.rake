# frozen_string_literal: true

namespace :redmine do
  namespace :dmsf do
    namespace :workflow do
      desc <<~END_DESC
        DMSF ワークフローのメンテナンス用タスク

        引数:
          days        : 停滞とみなす日数（デフォルト: 7）
          from_user_id: 移行元のユーザーID（'anonymous' 指定可）
          to_user_id  : 移行先のユーザーID
          revision_id : 特定のリビジョンのみ対象とする場合

        タスク:
          report       : 停滞または問題（担当者が削除済み等）のあるワークフローを表示
          reassign     : 担当者が anonymous または非アクティブなワークフローを再割り当て
          fix_history  : 承認履歴の実行者（anonymous）を特定のユーザーに一括更新

        例:
          rake redmine:dmsf:workflow:report days=10
          rake redmine:dmsf:workflow:reassign from_user_id=anonymous to_user_id=5
          rake redmine:dmsf:workflow:fix_history from_user_id=anonymous to_user_id=5 revision_id=123
      END_DESC

      task report: :environment do
        days = (ENV['days'] || 7).to_i
        threshold = Time.now - days.days

        puts "--- 停滞または問題のあるワークフローのレポート (しきい値: #{days}日) ---"

        # ワークフローが割り当てられている全リビジョンを取得（完了分を含む）
        revisions = DmsfFileRevision.visible.joins(:dmsf_file)
                                    .where.not(workflow: nil)

        puts "  チェック対象リビジョン数: #{revisions.count}"
        found_any = false

        revisions.each do |revision|
          workflow = revision.dmsf_workflow
          next unless workflow

          # すべてのアサインメント（過去のステップ・将来のステップを含む）をチェック
          assignments = revision.dmsf_workflow_step_assignment
          assignments.each do |assignment|
            user = assignment.user
            is_deleted = user.nil?
            is_anonymous = user&.anonymous?
            is_inactive = user && !user.active?
            # 開始日時がある場合のみ、しきい値と比較
            is_stalled = revision.dmsf_workflow_started_at && revision.dmsf_workflow_started_at < threshold

            if is_deleted || is_anonymous || is_inactive || is_stalled
              reason = []
              reason << "ユーザー削除済み" if is_deleted
              reason << "匿名ユーザー" if is_anonymous
              reason << "非アクティブ" if is_inactive && !is_anonymous
              reason << "停滞(#{days}日以上)" if is_stalled

              state_label = case revision.workflow
                            when DmsfWorkflow::STATE_WAITING_FOR_APPROVAL then "承認待ち"
                            when DmsfWorkflow::STATE_ASSIGNED then "割り当て済み"
                            when DmsfWorkflow::STATE_APPROVED then "承認済み"
                            when DmsfWorkflow::STATE_REJECTED then "却下済み"
                            when DmsfWorkflow::STATE_OBSOLETE then "廃止"
                            else "状態:#{revision.workflow}"
                            end

              puts "[Revision ##{revision.id}] #{revision.name} (#{state_label})"
              puts "  プロジェクト: #{revision.project&.name || 'N/A'}"
              if is_deleted
                puts "  現在の担当: (不明・削除済み) (ID: #{assignment.user_id})"
              else
                puts "  現在の担当: #{user.name} (ID: #{user.id})"
              end
              puts "  理由: #{reason.join(', ')}#{' (完了済みステップ)' unless assignment.add?(revision.id)}"
              puts "  開始日時: #{revision.dmsf_workflow_started_at || '(未開始)'}"
              puts "-" * 40
              found_any = true
            end
          end
        end

        puts "問題のあるワークフローは見つかりませんでした。" unless found_any
      end

      task reassign: :environment do
        from_id = ENV['from_user_id']
        to_id = ENV['to_user_id']

        if from_id.blank? || to_id.blank?
          puts "エラー: from_user_id と to_user_id を指定してください。"
          exit 1
        end

        from_user = from_id == 'anonymous' ? User.anonymous : User.find_by(id: from_id)
        to_user = User.find_by(id: to_id)

        # 移行先は必須
        if to_user.nil?
          puts "エラー: 移行先ユーザー (ID: #{to_id}) が見つかりません。"
          exit 1
        end

        # 移行元が User.find で見つからない場合（削除済み）でも ID 指定なら続行できるようにする
        from_user_id = if from_id == 'anonymous'
                         User.anonymous.id
                       elsif from_user
                         from_user.id
                       else
                         from_id.to_i
                       end

        from_label = from_user ? "#{from_user.name} (ID: #{from_user.id})" : "ユーザーID: #{from_user_id} (削除済み)"
        puts "#{from_label} から #{to_user.name} (ID: #{to_user.id}) へ再割り当てを開始します..."

        ActiveRecord::Base.transaction do
          # 1. 進行中のアサインメントを更新
          assignments = DmsfWorkflowStepAssignment.where(user_id: from_user_id)
          count = assignments.update_all(user_id: to_user.id)
          puts "  - DmsfWorkflowStepAssignment: #{count} 件更新"

          # 2. テンプレート（ステップ定義）を更新
          steps = DmsfWorkflowStep.where(user_id: from_user_id)
          count = steps.update_all(user_id: to_user.id)
          puts "  - DmsfWorkflowStep (テンプレート): #{count} 件更新"
        end
        puts "完了しました。"
      end

      task fix_history: :environment do
        from_id = ENV['from_user_id']
        to_id = ENV['to_user_id']
        rev_id = ENV['revision_id']
        dry_run = ENV['dry_run'].present?

        if from_id.blank? || to_id.blank?
          puts "エラー: from_user_id と to_user_id を指定してください。"
          exit 1
        end

        from_user = from_id == 'anonymous' ? User.anonymous : User.find_by(id: from_id)
        to_user = User.find_by(id: to_id)

        # 移行先は必須
        if to_user.nil?
          puts "エラー: 移行先ユーザー (ID: #{to_id}) が見つかりません。"
          exit 1
        end

        # 移行元が User.find で見つからない場合（削除済み）でも ID 指定なら続行できるようにする
        from_user_id = if from_id == 'anonymous'
                         User.anonymous.id
                       elsif from_user
                         from_user.id
                       else
                         from_id.to_i
                       end

        mode_label = dry_run ? "[DRY RUN] " : ""
        from_label = from_user ? "#{from_user.name} (ID: #{from_user.id})" : "ユーザーID: #{from_user_id} (削除済み)"
        puts "#{mode_label}承認履歴の修復を開始します (From: #{from_label}, To: #{to_user.name})..."

        query = DmsfWorkflowStepAction.where(author_id: from_user_id)
        if rev_id.present?
          query = query.joins(:dmsf_workflow_step_assignment)
                       .where(dmsf_workflow_step_assignments: { dmsf_file_revision_id: rev_id })
        end

        if dry_run
          # DRY RUN: 対象一覧を表示するのみ
          actions = query.includes(dmsf_workflow_step_assignment: {
            dmsf_workflow_step: :dmsf_workflow,
            dmsf_file_revision: :dmsf_file
          })
          puts "  対象件数: #{actions.count} 件"
          actions.each do |action|
            assignment = action.dmsf_workflow_step_assignment
            revision = assignment&.dmsf_file_revision
            workflow = assignment&.dmsf_workflow_step&.dmsf_workflow
            action_label = case action.action
                           when 1 then "承認"
                           when 2 then "却下"
                           when 3 then "委任"
                           when 4 then "割当"
                           when 5 then "開始"
                           end
            puts "  [Action ##{action.id}] #{action_label} | " \
                 "ファイル: #{revision&.name} (Revision ##{revision&.id}) | " \
                 "ワークフロー: #{workflow&.name} | " \
                 "実行日: #{action.created_at}"
          end
          puts "#{mode_label}更新は実行されていません。dry_run を外して再実行してください。"
        else
          ActiveRecord::Base.transaction do
            count = query.update_all(author_id: to_user.id)
            puts "  - DmsfWorkflowStepAction: #{count} 件更新"
          end
          puts "完了しました。"
        end
      end
    end
  end
end
