# frozen_string_literal: true

module Seeds::Exporters
  # Check the requested GitHub fields before the development mapper can supply a default or
  # skip a blank comment. A nullable field must still be present, even for a deleted author.
  class Github::Records
    def initialize(repo)
      @repo = repo
    end

    def check!(issues)
      issues.each do |issue|
        number = issue.fetch('number')
        check(issue.fetch('__typename') == 'Issue' && number.is_a?(Integer) && number.positive?)
        check(issue.fetch('url') == "https://github.com/#{@repo}/issues/#{number}")
        text(issue, 'title')
        check(issue.fetch('body').is_a?(String))
        attribution(issue)
        closure(issue)
        metadata(issue)
        issue.fetch('comments').each do |comment|
          text(comment, 'id')
          text(comment, 'body')
          attribution(comment)
          edited = comment.fetch('lastEditedAt')
          time(edited) if !edited.nil?
        end
      end
    end

    private

      def closure(issue)
        reason = issue.fetch('stateReason')
        closed = issue.fetch('closedAt')
        case issue.fetch('state')
        when 'OPEN'
          check(closed.nil? && [nil, 'REOPENED'].include?(reason))
        when 'CLOSED'
          check(reason.nil? || %w[COMPLETED NOT_PLANNED DUPLICATE].include?(reason))
          time(closed) if !closed.nil?
        else
          raise Github::Error, 'Unexpected GitHub issue state'
        end
      end

      def metadata(issue)
        issue.fetch('assignees').each { actor(it) }
        issue.fetch('labels').each { text(it, 'name') }
        %w[blocking blockedBy subIssues].each do |field|
          issue.fetch(field).each { text(it, 'url') }
        end
        parent = issue.fetch('parent')
        text(object(parent), 'url') if !parent.nil?
        milestone = issue.fetch('milestone')
        return if milestone.nil?

        text(object(milestone), 'title')
        text(milestone, 'url')
      end

      def attribution(record)
        author = record.fetch('author')
        actor(author) if !author.nil?
        time(record.fetch('createdAt'))
        time(record.fetch('updatedAt'))
      end

      def actor(person)
        text(object(person), '__typename')
        text(person, 'login')
      end

      def text(record, key)
        value = record.fetch(key)
        check(value.is_a?(String) && value.present?)
      end

      def object(value)
        check(value.is_a?(Hash))
        value
      end

      def time(value)
        check(value.is_a?(String))
        Time.iso8601(value)
      end

      def check(valid)
        raise Github::Error, 'Invalid GitHub record' if !valid
      end
  end
end
