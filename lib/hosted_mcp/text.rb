# frozen_string_literal: true

module HostedMcp
  # The text fallback that accompanies every structured result. Imported text is quoted and
  # bounded, and every shortening says how to continue, as in the stdio server.
  module Text
    CHUNK = 8192 # characters of one field per structured result
    EXCERPT = 2000 # characters of one field in the text fallback
    ESCAPES = { '"' => '\"', '\\' => '\\\\', "\a" => '\a', "\b" => '\b', "\f" => '\f', "\n" => '\n',
                "\r" => '\r', "\t" => '\t', "\v" => '\v' }.freeze
    PRINTABLE = /[\p{L}\p{M}\p{N}\p{P}\p{S} ]/
    # Imported titles can hide or reorder text with format characters and line separators.
    HIDDEN = /[[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]&&[^\n\t]]/

    module_function

    def str(row, key)
      value = row.is_a?(Hash) ? row[key] : nil
      value.is_a?(String) ? value : ''
    end

    def object(row, key) = row[key].is_a?(Hash) ? row[key] : {}
    def rows(row, key) = row[key].is_a?(Array) ? row[key].grep(Hash) : []

    # Go's %v for JSON values.
    def value(value) = value.nil? ? '<nil>' : value.to_s

    def plain(text) = text.gsub(HIDDEN, '')

    # Go's %q: a double-quoted literal that escapes anything not printable.
    def quote(value)
      body = value.each_char.map do |char|
        next ESCAPES[char] if ESCAPES.key?(char)
        next char if PRINTABLE.match?(char)

        code = char.ord
        if code < 0x80 then format('\x%02x', code)
        elsif code < 0x10000 then format('\u%04x', code)
        else format('\U%08x', code)
        end
      end
      "\"#{body.join}\""
    end

    def clip(value, size)
      return quote(value) if value.length <= size

      "#{quote(value[0, size])}… [truncated]"
    end

    # What people call the card, or empty for one without a number or an imported reference.
    def card_name(row)
      number = str(row, 'number')
      number.empty? ? str(row, 'reference') : number
    end

    def summary(row)
      ref = card_name(row)
      ref = str(row, 'id') if ref.empty?
      imported = str(row, 'reference')
      ref += "  (#{imported})" if !imported.empty? && imported != ref
      project = str(row, 'project')
      project = 'No project' if project.empty?
      state = str(row, 'status')
      state += ' (closed)' if row['closed'] == true
      open = row['open_blocker_count'].to_i
      state += "  ·  blocked by #{open}" if open.positive?
      "#{ref}  #{str(row, 'title')}  ·  #{str(row, 'organisation')} / #{project}  ·  #{state}"
    end

    def named(row) = "#{str(row, 'name')}#{code_suffix(row)}  #{str(row, 'id')}"

    # Only a project has one.
    def code_suffix(row)
      code = str(row, 'code')
      code.empty? ? '' : " (#{code})"
    end

    def bound_summary_title(row)
      title = str(row, 'title')
      return if title.length <= 512

      row['title'] = title[0, 512]
      row['truncated'] = true
      row['next'] = 'Call get_card with ref set to this id for the full title.'
    end

    def text_key(row, field) = field == 'body' ? str(row, 'id') : field

    # Keep large imports readable without consuming an entire discussion. Each field continues
    # on its own: a card keys offsets by field and a comment by its id. own reports whether the
    # offset was chosen for this field alone; the shared text_offset continues only cut fields.
    def bound(row, field, offset, own)
      value = row[field]
      return if !value.is_a?(String)
      return if value.length <= CHUNK && (!own || offset <= 0)

      key = text_key(row, field)
      offset = offset.clamp(0, value.length)
      finish = offset + [CHUNK, value.length - offset].min
      row[field] = value[offset...finish]
      # Report a shared offset only while every continued field starts at the same one.
      if !row.key?('text_offset')
        row['text_offset'] = offset if offsets(row, 'text_offsets').empty?
      elsif row['text_offset'] != offset
        row.delete('text_offset')
      end
      offsets(row, 'text_offsets')[key] = offset
      if finish < value.length
        row['truncated'] = true
        offsets(row, 'next_text_offsets')[key] = finish
        # The shared offset continues every field, so it must not skip any of them.
        shared = row['next_text_offset']
        row['next_text_offset'] = finish if !shared.is_a?(Integer) || finish < shared
        row['next'] = 'Repeat the same request and page with text_offsets set to next_text_offsets.'
      end
      # Fields that started at different offsets have no shared continuation.
      row.delete('next_text_offset') if !row.key?('text_offset')
    end

    def offsets(row, name)
      row[name] = {} if !row[name].is_a?(Hash)
      row[name]
    end

    # At most EXCERPT characters and the offset that continues the field (0 at its end).
    def excerpt(row, field)
      key = text_key(row, field)
      text = str(row, field)
      start = row['text_offsets'].is_a?(Hash) ? row['text_offsets'].fetch(key, 0) : 0
      return ["#{quote(text[0, EXCERPT])}… [truncated]", start + EXCERPT] if text.length > EXCERPT

      following = row['next_text_offsets'].is_a?(Hash) ? row['next_text_offsets'].fetch(key, 0) : 0
      return ["#{quote(text)}… [truncated]", following] if following.positive?

      [quote(text), 0]
    end

    # One bounded field and, if it was cut, the request that continues it.
    def field(row, name, label, request)
      text, following = excerpt(row, name)
      out = "\n#{label}: #{text}"
      if following.positive?
        out << "\n#{label} continues at character #{following}. Call #{request} and " \
               "text_offsets {#{JSON.generate(text_key(row, name))}: #{following}}."
      end
      out
    end

    def event(row)
      if row.key?('body')
        return "#{str(row,
                      'created_at')}  #{str(object(row, 'author'), 'name')}  #{str(row, 'id')}\n" \
               "#{value(row['body'])}"
      end

      fields = [str(row, 'created_at'), str(object(row, 'actor'), 'name')]
      fields << 'undo' if row['undo'] == true
      %w[action provider status outcome_name].each do |key|
        value = str(row, key)
        fields << value if !value.empty?
      end
      if row.key?('from_project_id') || row.key?('to_project_id')
        fields << "#{project_name(row, 'from')} → #{project_name(row, 'to')}"
      end
      cards = %w[former_parent_title other_card_title].map { str(row, it) }.reject(&:empty?)
      fields << cards.join(' → ') if cards.any?
      fields.join(' ')
    end

    # A relocation's null side is a card without a project, not a missing value.
    def project_name(row, side)
      return 'No project' if row["#{side}_project_id"].nil?

      name = str(row, "#{side}_project_name")
      name.empty? ? str(row, "#{side}_project_id") : name
    end

    # A comment body in chunks a text-only client can continue.
    def event_text(ref)
      lambda do |row|
        next clip(event(row), EXCERPT) if !row.key?('body')

        id = str(row, 'id')
        clip("#{str(row, 'created_at')}  #{str(object(row, 'author'), 'name')}  #{id}", 240) +
          field(row, 'body', "Comment #{id}",
                "list_comments with ref #{ref}, the same cursor and limit")
      end
    end

    # Every server field a write needs, marking what it shortens.
    def card(card, dataset_id)
      id = str(card, 'id')
      out = "Codaset: #{clip(summary(card.except('title')),
                             240)}\nID: #{id} · Dataset: #{dataset_id} · " \
             "History: #{value(card['history_seq'])} · Comments: #{value(card['comment_count'])}"
      out << "\nNumber: #{str(card, 'number')}" if !str(card, 'number').empty?
      %w[organisation_id project_id workflow_id status_id assignee_id].each do |key|
        out << "\n#{key}: #{str(card, key)}" if !str(card, key).empty?
      end
      out << relationships(card)
      out << field(card, 'title', 'Title', "get_card with ref #{id}")
      out << "\nActions:"
      actions = rows(card, 'actions')
      out << ' none' if actions.empty?
      actions.each { out << action(it) }
      return out << "\nDescription: none" if !card['description'].is_a?(String)

      out << field(card, 'description', 'Description', "get_card with ref #{id}")
    end

    # The card if there is one, then why the children before it were passed over.
    def next_child(body)
      skipped = rows(body, 'skipped')
      if (found = body['data'])
        name = card_name(found)
        name = clip(str(found, 'title'), 240) if name.empty?
        out = "Next child: #{name}\n#{card(found, body['dataset_id'])}"
      elsif skipped.empty? # Every child is either the next one or skipped.
        out = +'This card has no children.'
      else
        out = +'No child can be taken now.'
      end
      skipped.each { out << "\nSkipped: #{str(it, 'message')}" }
      missing = rows(body, 'workflows_not_given').map { "#{str(it, 'name')} (#{str(it, 'id')})" }
      out << "\nNo statuses given for: #{missing.join(', ')}." if missing.any?
      out
    end

    def relationships(card)
      out = +''
      id = str(card, 'id')
      out << parent(card)
      if card['child_count'].to_i.positive?
        out << "\nChildren: #{card['closed_child_count']} of #{card['child_count']} closed. " \
               "Call list_children with ref #{id} to read them."
      end
      if card['blocker_count'].to_i.positive?
        out << "\nBlocked by: #{card['open_blocker_count']} open of #{card['blocker_count']}. " \
               "Call list_blockers with ref #{id} to read them."
      end
      [%w[Blocks blocked_card_count list_blocked_cards],
       %w[Related related_count list_related]].each do |label, key, tool|
        count = card[key].to_i
        next if !count.positive?

        out << "\n#{label}: #{count} #{'card'.pluralize(count)}. " \
               "Call #{tool} with ref #{id} to read them."
      end
      out
    end

    def parent(card)
      id = str(card, 'parent_id')
      return '' if id.empty?

      title = clip(str(card, 'parent'), 240)
      number = str(card, 'parent_number')
      number.empty? ? "\nParent: #{title}  #{id}" : "\nParent: #{number} #{title} (#{id})"
    end

    def action(action)
      out = "\n  #{str(action, 'verb')}"
      %w[status status_id].each do |key|
        value = str(action, key)
        out << " #{clip(value, 120)}" if !value.empty?
      end
      if action['current'] == true then out << ' (current)'
      elsif action['allowed'] == true
        out << ' · allowed'
        out << ' · needs a person to confirm' if action['needs_confirmation'] == true
      else
        out << ' · blocked'
        message = str(object(action, 'refusal'), 'message')
        out << ": #{clip(message, 240)}" if !message.empty?
      end
      rows(action, 'warnings').each { out << " · warning: #{clip(str(it, 'message'), 240)}" }
      out
    end

    def workflow(row)
      out = +named(row)
      out << "\nMovement: #{str(row, 'movement')}\nOutcomes:"
      outcomes = {}
      rows(row, 'outcomes').each do |outcome|
        outcomes[str(outcome, 'id')] = str(outcome, 'name')
        out << "\n  #{named(outcome)} · success: #{value(outcome['success'])}"
      end
      out << "\nStatuses (board order):"
      statuses = rows(row, 'statuses')
      labels = statuses.to_h { [str(it, 'id'), str(it, 'label')] }
      # Staged workflows repeat status names, so rows show the same label as "moves to".
      statuses.each { out << status(it, outcomes, labels) }
      out << "\nYour roles:"
      rows(row, 'roles').each { out << "\n  #{named(it)}" }
      out
    end

    def status(status, outcomes, labels)
      name = str(status, 'label')
      name = str(status, 'name') if name.empty?
      out = "\n  #{name}  #{str(status, 'id')} · #{str(status, 'category')}"
      out << ' · final' if status['final'] == true
      closes = str(status, 'closes_with_outcome_id')
      out << " · closes as #{outcomes[closes]}" if !closes.empty?
      if status['allowed_destination_ids'].is_a?(Array)
        destinations = status['allowed_destination_ids'].map { labels[it.to_s].to_s }
        out << " · moves to: #{destinations.empty? ? 'none' : destinations.join(', ')}"
      end
      out << ' · requires assignee' if status['requires_assignee'] == true
      roles = rows(status, 'entry_roles').map { str(it, 'name') }
      out << " · one of: #{roles.join(', ')}" if roles.any?
      if !status['card_limit'].nil?
        mode = status['card_limit_blocks'] == true ? 'blocks' : 'warns'
        out << " · limit #{status['card_limit']} per project (#{mode})"
      end
      out
    end
  end
end
