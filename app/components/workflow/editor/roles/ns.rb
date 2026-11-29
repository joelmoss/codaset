# frozen_string_literal: true

module Components
  # The Roles panel: the workflow's own roles, which a status's entry rules name, and who holds each
  # one in the organisation that owns the workflow (ADR 0004). A linked copy takes its roles from
  # its source, but who holds them is its own organisation's choice.
  class Workflow::Editor::Roles < Workflow::Editor::Part
    prop :roles, _Array(::Role)
    prop :members, _Array(::User)
    # `{ status_id => [role_id, ...] }`: the roles each status lets move cards in.
    prop :admitted, Hash
    # `{ role_id => [user_id, ...] }`: who holds each role.
    prop :holders, Hash
    prop :manageable, _Boolean

    def view_template
      section(class: :@panel, id: 'roles', aria: { labelledby: 'roles-title' }) do
        panel_head('roles-title', 'Roles', <<~_.squish)
          The responsibilities this workflow names, such as Legal or Approver, and who in
          #{@workflow.organisation.name} holds each one. A status can let only people holding
          one of them move cards in.
        _
        if @roles.empty?
          p(class: :@empty) { 'No roles yet. Without any, anybody can move cards anywhere.' }
        else
          ol(class: :@rows) { @roles.each { render_row(it) } }
        end
        command_form('add_role', klass: :@add_form) do
          input(type: 'text', name: 'name', required: true, placeholder: 'New role',
                class: :@input, aria: { label: 'New role name' })
          button(type: 'submit', class: :@button) { 'Add role' }
        end
      end
    end

    private

      def render_row(role)
        count = @admitted.count { |_, role_ids| role_ids.include?(role.id) }
        li(class: :@row, id: "role-#{role.id}") do
          div(class: :@row_main) do
            command_form('rename_role', klass: :@grow, role_id: role.id) do
              input(type: 'text', name: 'name', value: role.name, required: true,
                    class: :@inline_input, aria: { label: 'Role name' },
                    data: { autosubmit: true })
            end
            span(class: :@count) { "#{count} #{'status'.pluralize(count)}" }
            div(class: :@tools) do
              command_form('remove_role', role_id: role.id) do
                icon_button("Remove #{role.name}", :trash)
              end
            end
          end
          render_holders(role)
        end
      end

      # Every member of the organisation as a chip, pressed for those holding the role. Each chip
      # is a form posting what clicking it would do, so it works without the script.
      def render_holders(role)
        holders = @holders.fetch(role.id, [])
        div(class: :@rules) do
          div(class: :@rule, role: 'group', aria: { label: "Who holds #{role.name}" }) do
            span(class: :@rule_label) { 'Held by' }
            div(class: :@chips) do
              @members.each do |user|
                held = holders.include?(user.id)
                command_form('set_role_holder', role_id: role.id, user_id: user.id,
                                                held: held ? '0' : '1') do
                  button(type: 'submit', class: :@chip, aria: { pressed: held.to_s },
                         data: { holder_chip: true }) { user.email_address }
                end
              end
            end
            span(class: :@rule_label) { 'Nobody yet' } if holders.empty? && !@manageable
          end
        end
      end
  end
end
