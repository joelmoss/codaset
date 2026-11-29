# frozen_string_literal: true

module Workflows
  # An entry rule: the roles a status admits cards from. A card moves in only when the person
  # moving it holds one of them (Workflow::Rules); naming none lets anybody. Replaces the whole set,
  # so the editor's chips each post the set they would leave behind.
  class SetStatusRoles < Command
    prop :status_id, String
    prop :role_ids, _Array(String)

    def self.editor_section = :status

    def perform
      status = find_status(@status_id)
      roles = @role_ids.uniq.map { find_role(it) }

      status.status_roles.where.not(role: roles).delete_all # rubocop:disable Codaset/BulkCardWrite -- rule rows, workflow locked
      roles.each { status.status_roles.find_or_create_by!(role: it) }

      record(status: status.name, roles: or_list(roles.map(&:name)),
             variant: roles.any? ? 'on' : 'off')
      status
    end

    private

      def or_list(names)
        names.to_sentence(two_words_connector: ' or ',
                          last_word_connector: ' or ')
      end
  end
end
