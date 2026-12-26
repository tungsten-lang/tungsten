#!/usr/bin/env ruby
# frozen_string_literal: true

# The compiler merges functions whose content encodings are equal, so a WIRE
# field that the encoder skips can turn two different functions into one.
# encode_inst (compiler/lib/content_hash.w) encodes most instructions field by
# field and cannot skip one by accident; its hand-written arms can. This check
# fails when an arm neither encodes a schema field nor lists it below, and when
# an arm reads one instruction through another's slot numbers and they differ.

require "json"

ROOT = File.expand_path("..", __dir__)
SCHEMA_PATH = File.join(ROOT, "compiler/wire_instruction_schema.json")
SOURCE_PATH = File.join(ROOT, "compiler/lib/content_hash.w")

# Fields an arm may leave out, each with the reason. Fields the encoder gives
# the role :ignored may be left out of any arm.
ARM_OMISSIONS = {
  "call_loc_set_col" => { "temp_ptr" => "scratch register, unused after the instruction" },
  "call_method_i64" => { "temp_args_val" => "scratch register, unused after the instruction" },
  "nanbox_int" => { "temp_masked" => "scratch register, unused after the instruction" },
  "nanunbox_int" => { "temp_shl" => "scratch register, unused after the instruction" },
  "string_i64" => {
    "byte_len" => "follows from the text", "temp_ptr" => "scratch register, unused after the instruction"
  },
  "symbol_i64" => {
    "byte_len" => "follows from the text", "temp_ptr" => "scratch register, unused after the instruction"
  }
}.freeze

schema = JSON.parse(File.read(SCHEMA_PATH))
source = File.read(SOURCE_PATH)
failures = []

roles = source[/^content_hash_field_roles = \{\n(.*?)^\}/m, 1]
abort "content hash fields: content_hash_field_roles not found in #{SOURCE_PATH}" unless roles
ignored = roles.scan(/^\s+(\w+): :ignored/).flatten
known_fields = schema.values.flatten.uniq + %w[op]
roles.scan(/^\s+(\w+): :/).flatten.each do |field|
  failures << "content_hash_field_roles names #{field}, which no WIRE instruction has" unless known_fields.include?(field)
end

encoder = source[/^-> encode_inst\(.*?(?=^\S)/m]
abort "content hash fields: encode_inst not found in #{SOURCE_PATH}" unless encoder
unless encoder.include?("encode_instruction_fields(")
  failures << "encode_inst no longer ends in encode_instruction_fields, so other instructions may skip fields"
end

slot_owners = schema.keys.sort_by { |op| -op.length }
arms = encoder.split(/^  when /).drop(1)
arms.each do |arm|
  heading, body = arm.split("\n", 2)
  body = body[/\A(?:    .*\n|\s*\n)*/]
  ops = heading.scan(/WIRE_KIND_(\w+)/).flatten.map(&:downcase)
  slots = body.scan(/WIRE_SLOT_(\w+)/).flatten.map(&:downcase).uniq
  by_name = body.scan(/wire_get\(inst, :(\w+)\)/).flatten

  ops.each do |op|
    fields = schema[op]
    next failures << "encode_inst has an arm for #{op}, which is not in the schema" unless fields

    encoded = by_name.dup
    slots.each do |slot|
      owner = slot_owners.find { |name| slot.start_with?("#{name}_") && schema[name].include?(slot.delete_prefix("#{name}_")) }
      next failures << "the #{op} arm reads unknown slot #{slot}" unless owner

      field = slot.delete_prefix("#{owner}_")
      if fields.index(field) == schema[owner].index(field)
        encoded << field
      else
        failures << "the #{op} arm reads #{field} through #{owner}'s slot number, which differs"
      end
    end

    omitted = ARM_OMISSIONS.fetch(op, {})
    (fields - encoded - ignored - omitted.keys).each do |field|
      failures << "the #{op} arm does not encode #{field}"
    end
    (omitted.keys & encoded).each { |field| failures << "ARM_OMISSIONS lists #{op}.#{field}, which the arm encodes" }
  end
end

if failures.any?
  warn "content hash fields: FAIL (#{failures.size})"
  failures.uniq.each { |failure| warn "  - #{failure}" }
  warn "Two functions that differ only in such a field would be merged into one."
  exit 1
end

covered = arms.sum { |arm| arm.lines.first.scan("WIRE_KIND_").size }
puts "content hash fields: #{covered} instructions in hand-written arms and #{schema.size - covered} encoded field by field, none skipped"
