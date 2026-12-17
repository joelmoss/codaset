# frozen_string_literal: true

module Seeds::Exporters
  class Shortcut::Workspace
    SEARCH = '/api/v3/search/stories'
    PAGE_LIMIT = 1000
    # StorySlim lists task IDs and has no pull requests. Everything else we export from both
    # reads must be stable, even if updated_at has not changed.
    REVISION = (Shortcut::METADATA - %w[tasks pull_requests] +
                %w[workflow_id workflow_state_id updated_at created_at owner_ids requested_by_id
                   story_type app_url name description]).freeze
    # Description is optional on slim reads but mandatory on full pages. Export-only metadata
    # may come from either. An explicit false, nil or empty list is a value and must agree.
    SUPPLEMENTAL = %w[estimate labels label_ids story_links blocked blocker previous_iteration_ids
                      completed_at_override description].freeze
    class DailyLimit < StandardError
    end

    def initialize(configs, request)
      @configs = configs
      @request = request
    end

    def read
      slug = @request.call(:get, 'member').dig('workspace2', 'url_slug')
      if slug.blank? || @configs.pluck('workspace').uniq != [slug]
        raise ArgumentError, 'Unexpected Shortcut workspace'
      end

      workflows = @request.call(:get, 'workflows')
      verify_workflows(workflows)
      fields = @request.call(:get, 'custom-fields')
      verify_fields(fields)
      states = workflows.flat_map { it.fetch('states') }
      verify_ids(states)
      before = inventory(workflows)
      stories = Shortcut::ARCHIVED.flat_map do |archived|
        partition = before.select { |_, row| row.fetch('archived') == archived }
        dates = partition.values.map { Date.iso8601(it.fetch('created_at')) }
        search(archived, dates.min, dates.max, ids: partition.keys)
      end
      verify_ids(stories)
      stories.each { |story| reconcile(story, before[story.fetch('id')]) }
      raise ArgumentError, 'Shortcut stories changed' if before != inventory(workflows)

      verify_counts(states, stories)
      { 'workflows' => workflows, 'members' => @request.call(:get, 'members'),
        'custom_fields' => fields, 'stories' => stories }
    end

    private

      # POST stories/search is an unpaged read returning StorySlim. Bracket the independently
      # paged full-text search with two inventories so a move behind either cursor can't be
      # hidden by unchanged counts or by a stale search index.
      def inventory(workflows)
        index = {}
        workflows.each do |workflow|
          workflow.fetch('states').each do |state|
            Shortcut::ARCHIVED.each do |archived|
              state_id = state.fetch('id')
              rows = @request.call(:post, 'stories/search', workflow_state_id: state_id, archived:)
              raise ArgumentError, 'Invalid Shortcut inventory' if !rows.is_a?(Array)

              rows.each do |story|
                id = story.fetch('id')
                bucket = story.values_at('workflow_id', 'workflow_state_id', 'archived')
                if !id.is_a?(Integer) || !id.positive? || index.key?(id) ||
                   bucket != [workflow.fetch('id'), state_id, archived]
                  raise ArgumentError, 'Overlapping or misplaced Shortcut story'
                end

                index[id] = revision(story, story.fetch('comment_ids'), story.fetch('task_ids'))
              end
            end
          end
        end
        index
      end

      def reconcile(story, expected)
        raise ArgumentError, 'Unexpected Shortcut story' if !expected

        actual = full_revision(story)
        if expected.except(*SUPPLEMENTAL) != actual.except(*SUPPLEMENTAL)
          raise ArgumentError, 'Shortcut stories changed'
        end

        story.merge!(expected.slice(*SUPPLEMENTAL)) do |_, detail, inventory|
          raise ArgumentError, 'Shortcut metadata changed' if detail != inventory

          detail
        end
        verify_child_ids(story, 'label_ids', story.fetch('labels', []))
      end

      def verify_child_ids(story, key, records)
        return if !story.key?(key)

        ids = story.fetch(key)
        return if ids.is_a?(Array) && records.is_a?(Array) && records.pluck('id').sort == ids.sort

        raise ArgumentError, "Incomplete Shortcut #{key}"
      end

      def full_revision(story)
        if !story['description'].is_a?(String) ||
           %w[comments tasks pull_requests].any? { !story[it].is_a?(Array) }
          raise ArgumentError, 'Incomplete Shortcut story detail'
        end

        comments = story.fetch('comments')
        verify_ids(comments)
        verify_ids(story.fetch('tasks'))
        verify_child_ids(story, 'comment_ids', comments)
        verify_child_ids(story, 'task_ids', story.fetch('tasks'))
        comments.each do |comment|
          if comment['story_id'] != story.fetch('id') ||
             (!comment['deleted'] && !comment['text'].is_a?(String))
            raise ArgumentError, 'Incomplete Shortcut discussion'
          end
        end
        revision(story, comments.pluck('id'), story.fetch('tasks').pluck('id'))
      end

      def revision(story, comments, tasks)
        if !story['custom_fields'].is_a?(Array)
          raise ArgumentError, 'Incomplete Shortcut custom fields'
        end

        if [true, false].exclude?(story['completed']) ||
           %w[bug feature chore].exclude?(story['story_type'])
          raise ArgumentError, 'Unexpected Shortcut completion or type'
        end

        story.slice(*REVISION).merge(comment_ids: comments.sort, task_ids: tasks.sort)
      end

      def verify_ids(records)
        ids = records.pluck('id')
        return if !(ids.any?(&:blank?) || ids.uniq.size != ids.size)

        raise ArgumentError, 'Missing or duplicate Shortcut identifier'
      end

      def verify_workflows(workflows)
        verify_ids(workflows)
        names = %w[Engineering Everyone]
        if workflows.pluck('name').sort != names ||
           @configs.pluck('shortcut_workflow').sort != names
          raise ArgumentError, 'Unexpected Shortcut workflows'
        end

        @configs.each do |config|
          workflow = workflows.find { it.fetch('name') == config.fetch('shortcut_workflow') }
          states = workflow.fetch('states').sort_by { it.fetch('position') }
          if !config['snapshot'] || states.pluck('name') != config.fetch('snapshot_statuses').keys
            raise ArgumentError, 'Unexpected Shortcut states'
          end
        end
      end

      def verify_fields(fields)
        verify_ids(fields)
        ['Technical Area', 'Product Area'].each do |name|
          matches = fields.select { it['name'] == name }
          if matches.size != 1 || matches.first['enabled'] == false
            raise ArgumentError, 'Missing or ambiguous Shortcut field'
          end
        end
        values = fields.find { it['name'] == 'Technical Area' }.fetch('values')
        verify_ids(values)
        @configs.first.fetch('technical_areas').each_key do |name|
          if values.count { it['value'] == name } != 1
            raise ArgumentError, 'Missing or ambiguous Technical Area'
          end
        end
      end

      def verify_counts(states, stories)
        # num_stories doesn't specify archive inclusion. Require one consistent interpretation
        # across both workflows; the two search totals check each archive partition separately.
        all = stories.pluck('workflow_state_id').tally
        active = stories.reject { it.fetch('archived') }.pluck('workflow_state_id').tally
        return if [all, active].any? do |counts|
          states.all? { it.fetch('num_stories') == counts.fetch(it.fetch('id'), 0) }
        end

        raise ArgumentError, 'Shortcut workflow totals disagree'
      end

      def search(archived, first, last, ids: nil)
        query = archived ? 'is:archived' : '!is:archived'
        query += " created:#{first}..#{last}" if !ids
        path = "#{SEARCH}?#{URI.encode_www_form(query:, page_size: 250, detail: 'full')}"
        stories = []
        seen = Set.new
        total = nil
        while path
          if !path.is_a?(String) || !path.start_with?("#{SEARCH}?") || !seen.add?(path)
            raise ArgumentError, 'Invalid Shortcut page'
          end

          page = @request.call(:get, path)
          total ||= page.fetch('total')
          if !total.is_a?(Integer) || total != page.fetch('total') || (ids && total != ids.size)
            raise ArgumentError, 'Shortcut search total changed'
          end

          if total > PAGE_LIMIT
            stories = split_search(archived, first, last, ranged: ids.nil?)
            break
          end
          batch = page.fetch('data')
          if batch.any? { it.fetch('archived') != archived }
            raise ArgumentError, 'Wrong Shortcut archive partition'
          end

          stories.concat(batch)
          path = page.fetch('next')
          if !path.nil? && (!path || batch.empty? || stories.size >= total)
            raise ArgumentError, 'Unexpected Shortcut continuation'
          end
        end
        raise ArgumentError, 'Incomplete Shortcut search' if stories.size != total

        stories
      rescue DailyLimit
        # Each archive partition's top-level search has the inventory's verified IDs; the date
        # ranges it splits into pass the limit back up to it. If a bulk migration filled even one
        # day, read those stories individually rather than truncate the history.
        raise if !ids

        ids.map do |id|
          story = @request.call(:get, "stories/#{id}")
          raise ArgumentError, 'Wrong Shortcut story' if story.fetch('id') != id

          story
        end
      end

      # v3 exposes a total but only the first 1,000 hits. Keep that total as a cross-check
      # and bisect by inclusive creation dates, allowing a day either side for timezone offsets.
      def split_search(archived, first, last, ranged:)
        raise DailyLimit if first == last && ranged

        first -= 1 if !ranged
        last += 1 if !ranged
        middle = first + ((last - first).to_i / 2)
        search(archived, first, middle) + search(archived, middle + 1, last)
      end
  end
end
