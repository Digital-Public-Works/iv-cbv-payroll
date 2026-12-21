require "rails_helper"

RSpec.describe Aggregators::FormatMethods::PayrollDate do
  describe ".parse" do
    context "with an ISO date or timestamp" do
      {
        "2021-01-02" => Date.new(2021, 1, 2),
        "2021/01/02" => Date.new(2021, 1, 2),
        "2025.03.06" => Date.new(2025, 3, 6),
        "2021-1-31" => Date.new(2021, 1, 31),
        " 2021-01-02 " => Date.new(2021, 1, 2),
        "20210102" => Date.new(2021, 1, 2),
        "20210102T083000Z" => Date.new(2021, 1, 2),
        "2025-03-06T12:34:56Z" => Date.new(2025, 3, 6),
        "2020-12-07T23:30:39.424285+00:00" => Date.new(2020, 12, 7),
        "2021-09-15T23:59:59-05:00" => Date.new(2021, 9, 15),
        "2021-09-15 08:30:00" => Date.new(2021, 9, 15)
      }.each do |text, date|
        it "reads #{text.inspect}" do
          expect(described_class.parse(text)).to eq(date)
        end
      end
    end

    context "with a US date, year last" do
      {
        "01/02/2021" => Date.new(2021, 1, 2),
        "1/2/2021" => Date.new(2021, 1, 2),
        "12/31/2021" => Date.new(2021, 12, 31),
        "12/31/2021 08:30:00" => Date.new(2021, 12, 31),
        "01/02/21" => Date.new(2021, 1, 2),
        "1/2/05" => Date.new(2005, 1, 2),
        "01-02-2021" => Date.new(2021, 1, 2),
        "07-16-1988" => Date.new(1988, 7, 16),
        "1-2-21" => Date.new(2021, 1, 2),
        "03.06.2025" => Date.new(2025, 3, 6),
        "6.3.2025" => Date.new(2025, 6, 3),
        "3.6.25" => Date.new(2025, 3, 6),
        "02/29/2024" => Date.new(2024, 2, 29)
      }.each do |text, date|
        it "reads #{text.inspect} month-first" do
          expect(described_class.parse(text)).to eq(date)
        end
      end
    end

    context "with the month written out" do
      {
        "March 6, 2025" => Date.new(2025, 3, 6),
        "march 6 2025" => Date.new(2025, 3, 6),
        "Mar 6, 2025" => Date.new(2025, 3, 6),
        "Mar. 6, 2025" => Date.new(2025, 3, 6),
        "Sept 6, 2025" => Date.new(2025, 9, 6),
        "March 6th, 2025" => Date.new(2025, 3, 6),
        "Thursday, March 6, 2025" => Date.new(2025, 3, 6),
        "March 6, 2025 08:30 AM" => Date.new(2025, 3, 6),
        "6 March 2025" => Date.new(2025, 3, 6),
        "06-Mar-2025" => Date.new(2025, 3, 6),
        "1st May 2025" => Date.new(2025, 5, 1),
        "6 Mar 25" => Date.new(2025, 3, 6),
        "Mar 6, 25" => Date.new(2025, 3, 6),
        "Mar-06-2025" => Date.new(2025, 3, 6),
        "Mar/06/2025" => Date.new(2025, 3, 6),
        "March-6-25" => Date.new(2025, 3, 6)
      }.each do |text, date|
        it "reads #{text.inspect}" do
          expect(described_class.parse(text)).to eq(date)
        end
      end
    end

    context "with a date or time object" do
      it "returns its date" do
        expect(described_class.parse(Date.new(2021, 1, 2))).to eq(Date.new(2021, 1, 2))
        expect(described_class.parse(DateTime.new(2021, 1, 2, 23, 30))).to eq(Date.new(2021, 1, 2))
        expect(described_class.parse(Time.utc(2021, 1, 2, 23, 30))).to eq(Date.new(2021, 1, 2))
      end
    end

    context "with a date that isn't valid month-first" do
      [ "13/02/2021", "31/12/2021", "13-02-2021", "13.02.2021", "02/30/2021", "02/29/2023", "2021-13-45", "20211345", "Marble 6, 2025", "February 30, 2025" ].each do |text|
        it "returns nil for #{text.inspect} and never reads it day-first" do
          expect(described_class.parse(text)).to be_nil
        end
      end
    end

    context "with a year that can't be a payroll date" do
      [ "0000-01-01", "0021-01-02", "1899-12-31", "2101-01-01", "9999-12-31", "01/02/1899", "March 6, 2101", Date.new(21, 1, 2), Date.new(10_000, 1, 1) ].each do |value|
        it "returns nil for #{value.inspect}" do
          expect(described_class.parse(value)).to be_nil
        end
      end

      it "reads the first and last years it accepts" do
        expect(described_class.parse("1900-01-01")).to eq(Date.new(1900, 1, 1))
        expect(described_class.parse("12/31/2100")).to eq(Date.new(2100, 12, 31))
      end
    end

    context "with something that isn't a date" do
      [ nil, "", "  ", "not a date", "next Tuesday", "last Tuesday-ish", "Tuesday", "1/2", "01/02/202", "01-02/2021", "01.02/2021", "12:30", "2025", "3.50", "Mar 6 12:30", "Thu, 06 Mar 2025", 7, [], {} ].each do |value|
        it "returns nil for #{value.inspect}" do
          expect(described_class.parse(value)).to be_nil
        end
      end
    end
  end
end
