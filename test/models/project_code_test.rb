# frozen_string_literal: true

require 'test_helper'

class ProjectCodeTest < ActiveSupport::TestCase
  def project(name, organisation: organisations(:acme), **)
    Project.create(name:, organisation:, **)
  end

  test 'is suggested from the name, and never one already used' do
    names = ['Codaset', 'Codasetter', 'Proscenium UI', 'Équipe', '2 Fast', 'X', 'Support Cases']
    assert_equal(%w[CODA CODA2 PU EQUI PROJ PROJ2 SC2], names.map { project(it).code })
  end

  test 'a code stays its project’s, even once changed or deleted' do
    codaset = project('Codaset')
    codaset.update!(code: 'cds')
    assert project('Other', code: 'CODA').errors.of_kind?(:code, :taken)
    assert codaset.update(code: 'CODA')

    codaset.destroy!
    assert project('Another', code: 'CDS').errors.of_kind?(:code, :taken)
    assert_predicate project('Theirs', organisation: organisations(:globex), code: 'CDS'),
                     :persisted?
  end

  test 'is letters and numbers from a letter, and not the one Shortcut stories have' do
    ['A', '1A', 'TOOLONG', 'A-B', 'A B'].each do |code|
      assert project("Project #{code}", code:).errors.of_kind?(:code, :invalid)
    end
    assert project('Shortcut', code: 'sc').errors.of_kind?(:code, :taken)
    codaset = project('Codaset')
    assert_not codaset.update(code: '')
  end
end
