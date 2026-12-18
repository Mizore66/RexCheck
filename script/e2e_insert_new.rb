# frozen_string_literal: true

require_relative "main_fixture_runtime"
row = MainFixture.pool("newcomer")
MainFixture.write_row(row)
puts "e2e inserted #{row['address']}"
