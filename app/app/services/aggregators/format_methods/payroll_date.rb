# Reads the dates payroll providers send. It is the one reader for the report
# pages, the PDF and the webhook JSON, so a date shown in one is sent in the other.

module Aggregators::FormatMethods::PayrollDate
  FORMATS = [
    # 2021-01-02, 2021/1/2, 2021.01.02, 2021-01-02T08:30:00Z
    %r{\A(?<year>\d{4})(?<separator>[-/.])(?<month>\d{1,2})\k<separator>(?<day>\d{1,2})(?=\z|[T ])},
    # 01/02/2021, 1-2-2021, 01.02.2021, 01/02/21 (a two-digit year is 20YY)
    %r{\A(?<month>\d{1,2})(?<separator>[-/.])(?<day>\d{1,2})\k<separator>(?<year>\d{4}|\d{2})(?=\z|[T ,])},
    # 20210102
    /\A(?<year>\d{4})(?<month>\d{2})(?<day>\d{2})(?=\z|T)/,
    # March 6, 2025; Mar. 6 2025; Thursday, March 6th, 2025; Mar-06-2025; Mar 6, 25
    %r{\A(?:[a-z]+,?\s+)?(?<month_name>[a-z]{3,9})\.?[\s/-]+(?<day>\d{1,2})(?:st|nd|rd|th)?,?[\s/-]+(?<year>\d{4}|\d{2})(?=\z|[T ,])}i,
    # 6 March 2025; 06-Mar-2025; 6 Mar 25
    %r{\A(?<day>\d{1,2})(?:st|nd|rd|th)?[\s/-]+(?<month_name>[a-z]{3,9})\.?,?[\s/-]+(?<year>\d{4}|\d{2})(?=\z|[T ,])}i
  ].freeze

  # A year outside this range is a typo or a placeholder, not a payroll date
  YEARS = (1900..2100)

  # Returns a Date, or nil when the value isn't a date in one of the formats above
  # or its year is outside YEARS.
  def self.parse(value)
    date = value.respond_to?(:strftime) ? value.to_date : from_text(value.to_s.strip)
    date if date && YEARS.cover?(date.year)
  end

  def self.from_text(text)
    FORMATS.each do |format|
      match = format.match(text)
      return from_parts(match) if match
    end
    nil
  end
  private_class_method :from_text

  def self.from_parts(match)
    year = match[:year].to_i
    year += 2000 if match[:year].length == 2
    month = match.names.include?("month_name") ? month_number(match[:month_name]) : match[:month].to_i
    day = match[:day].to_i

    Date.new(year, month, day) if month && Date.valid_date?(year, month, day)
  end
  private_class_method :from_parts

  # Matches on the start of the month's name, so an abbreviation works like the
  # full name: "Mar" and "March" are 3; "Sep", "Sept" and "September" are 9.
  def self.month_number(name)
    Date::MONTHNAMES.index { |month| month&.downcase&.start_with?(name.downcase) }
  end
  private_class_method :month_number
end
