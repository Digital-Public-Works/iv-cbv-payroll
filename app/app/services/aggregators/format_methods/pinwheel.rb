module Aggregators::FormatMethods::Pinwheel
  # See on Google Drive:
  # "Pinwheel Payroll Providers (Sandbox/Production) 2024-07-02"
  # "Mapping in Code" sheet
  #
  # We have to do this by matching employer_name because there is no employer
  # ID in any of the pinwheel endpoints.
  GIG_PLATFORM_NAMES = [
    "Airbnb (Host)", "Amazon Flex", "Bite Squad", "Care.com", "DoorDash (Dasher)",
    "Ebay (Seller)", "Etsy", "Field Agent", "GrubHub (Driver)", "Handy",
    "Instacart (Full Service Shopper)", "Lyft (Driver)", "OnlyFans",
    "Patreon (Freelancer)", "Poshmark (Seller)", "Postmates (Fleet)",
    "Roadie", "Shipt (Shopper)", "Shopify Store", "Thumbtack, Inc.",
    "Twitch", "Uber (Driver)", "Via (Driver)", "Wonolo",
    "Spark (Driver)", "Uber Eats (Driver)",
    "Senpex (Courier)", "TaskRabbit", "Waitr", "GOAT", "StockX"
  ]

  # high confidence that these 'shift types' mean 'gig'
  GIG_SHIFT_TYPES = %w[rideshare delivery]

  # the shift type for ordinary employment
  W2_SHIFT_TYPES = %w[shift]

  def self.hours(earnings)
    base_hours = earnings
      .filter { |e| e["category"] != "overtime" }
      .map { |e| e["hours"] }
      .compact
      .max
    base_hours = Float(base_hours, exception: false)
    return unless base_hours

    # Add overtime hours to the base hours, because they tend to be additional
    # work beyond the other entries. (As opposed to category="premium", which
    # often duplicates other earnings' hours.)
    #
    # See FFS-1773.
    overtime_hours = earnings
      .filter { |e| e["category"] == "overtime" }
      .sum { |e| Float(e["hours"], exception: false) || 0.0 }

    base_hours + overtime_hours
  end

  def self.hours_by_earning_category(earnings)
    earnings
      .filter { |e| Float(e["hours"], exception: false)&.positive? }
      .group_by { |e| e["category"] }
      .transform_values { |earnings| earnings.sum { |e| Float(e["hours"], exception: false) || 0.0 } }
  end

  def self.total_earnings_amount(earnings)
    earnings.sum { |earning| earning["amount"] || 0 }
  end

  def self.employment_type(employer_name)
    if GIG_PLATFORM_NAMES.include?(employer_name)
      :gig
    else
      :w2
    end
  end

  # if most shift types are in the 'gig type' list, treat this as gig work
  def self.gig_shift_types?(shift_types)
    mostly?(shift_types, GIG_SHIFT_TYPES)
  end

  # if most shift types are in the 'shift type' list, treat this as w2
  def self.w2_shift_types?(shift_types)
    mostly?(shift_types, W2_SHIFT_TYPES)
  end

  def self.mostly?(shift_types, types)
    return false if shift_types.empty?

    shift_types.count { |type| types.include?(type) } > shift_types.size / 2.0
  end
end
