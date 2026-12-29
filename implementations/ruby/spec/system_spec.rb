# frozen_string_literal: true

require "etc"

RSpec.describe "System.physical_memory_bytes" do
  subject(:memory) { Tungsten.run("System.physical_memory_bytes") }

  before do
    # Exercise both queries even on hosts without these sysconf selectors.
    stub_const("Etc::SC_PHYS_PAGES", :pages)
    stub_const("Etc::SC_PAGESIZE", :page_size)
  end

  it "returns the installed page count times the host page size" do
    allow(Etc).to receive(:sysconf).with(:pages).and_return(4_194_304)
    allow(Etc).to receive(:sysconf).with(:page_size).and_return(16_384)

    expect(memory).to eq(68_719_476_736)
  end

  it "reports zero when the host has no physical page count" do
    hide_const("Etc::SC_PHYS_PAGES")
    expect(memory).to eq(0)
  end

  it "reports zero for an indeterminate page size" do
    allow(Etc).to receive(:sysconf).with(:pages).and_return(1024)
    allow(Etc).to receive(:sysconf).with(:page_size).and_return(nil)

    expect(memory).to eq(0)
  end

  it "reports zero when the host rejects the query" do
    allow(Etc).to receive(:sysconf).and_raise(Errno::EINVAL)
    expect(memory).to eq(0)
  end
end
