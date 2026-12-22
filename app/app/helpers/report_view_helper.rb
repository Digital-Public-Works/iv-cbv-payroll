module ReportViewHelper
  # Federal rates used in report calculations
  FEDERAL_MINIMUM_WAGE_DOLLARS = 7.25

  def format_hours(hour)
    return hour unless Float(hour, exception: false).present?
    hour.to_f.round(2)
  end

  def federal_cents_per_mile(year, month)
    case year
    when 2024
      67
    when 2025
      70
    when 2026
      # The 2026 rate introduces mid-year adjustments
      if month < 7
        # 2026 Jan-Jun introduces a half-cent.
        # This results in a float value instead of an integer.
        # If you plan to use this value for more extensive calculations, you will need to consider
        # how it might be rounded via aggregations.
        72.5
      else
        76
      end
    else
      76
    end
  end

  # Default format is Month Day, Year (e.g. January 1, 2020)
  def format_parsed_date(date, format = :long)
    I18n.l(date.to_date, format: format)
  end

  def format_date(timestamp_string, format = :long)
    begin
      parsed_date = timestamp_string.is_a?(String) ? Aggregators::FormatMethods::PayrollDate.parse(timestamp_string) : timestamp_string.to_date
      I18n.l(parsed_date, format: format)
    rescue
      timestamp_string
    end
  end

  def format_money(dollars_in_cents)
    number_to_currency(dollars_in_cents.to_f / 100)
  end

  # Formats cents to currency with 3 decimal precision when there are subcents (e.g., 72.5 cents -> "$0.725"),
  # otherwise uses standard 2 decimal precision (e.g., 70 cents -> "$0.70").
  # Use case: federal mileage rate is published in subcents
  def format_money_with_subcents(dollars_in_cents)
    precision = (dollars_in_cents * 10) % 10 != 0 ? 3 : 2
    number_to_currency(dollars_in_cents.to_f / 100, precision: precision)
  end

  def format_boolean(boolean_value)
    case boolean_value
    when true, "true"
      I18n.t("us_form_with.boolean_true")
    when false, "false"
      I18n.t("us_form_with.boolean_false")
    when nil
      I18n.t("shared.not_applicable")
    else
      raise ArgumentError, "format_boolean only accepts true, false, 'true', 'false', or nil. Got: #{boolean_value.inspect}"
    end
  end

  def format_phone_number(phone_number)
    return phone_number if phone_number.blank?

    digits = phone_number.to_s.gsub(/\D/, "")
    digits = digits[1..] if digits.length == 11 && digits.start_with?("1")
    return phone_number unless digits.length == 10

    number_to_phone(digits)
  end

  def format_string(string)
    return I18n.t("shared.not_applicable") if string.blank?

    string
  end

  def report_data_range(report, account_id = nil)
    if account_id
      days = report.fetched_days_for_account(account_id)
    else
      days = report.fetched_days
    end

    case days
    when 90
      t("shared.report_data_range.ninety_days")
    when 182
      t("shared.report_data_range.six_months")
    else
      raise "Missing i18n key in `shared.report_data_range` for value = #{days}"
    end
  end

  def translate_aggregator_value(namespace, value)
    return unless value.present?

    i18n_key = "aggregator_strings.#{namespace}.#{value}"

    # convert the key to snake_case, replacing hyphens with underscores
    i18n_key = i18n_key.gsub("-", "_").downcase

    if I18n.exists?(i18n_key)
      I18n.t(i18n_key)
    elsif I18n.locale == :en
      # if the key isn't in spanish, just return the original value
      value
    else
      if Rails.env.development? || Rails.env.test?
        raise "Missing aggregator translation for #{namespace}.#{value}"
      end

      # In production, log warning and return original value
      Rails.logger.warn "Unknown aggregator value for #{namespace}: #{value}"

      value
    end
  end

  def format_month_string(month_string, summary)
    formatted_month = I18n.l(Date.strptime(month_string, "%Y-%m"), format: "%B %Y")&.humanize
    if summary[:partial_month_range][:is_partial_month]
      formatted_month = "#{formatted_month} #{t("components.report.monthly_summary_table.partial_month_text_simple")}"
    end
    formatted_month
  end
end
