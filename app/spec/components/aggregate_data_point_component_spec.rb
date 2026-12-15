# frozen_string_literal: true

require "rails_helper"

RSpec.describe AggregateDataPointComponent, type: :component do
  describe "#pay_period" do
    it "renders with valid dates" do
      expect(
        render_inline(described_class.new(:pay_period, "2024-01-01", "2024-01-15"))
      ).to have_text(
        "January 1, 2024 to January 15, 2024"
      )
    end
  end

  describe "#pay_gross" do
    it "renders with valid amount" do
      expect(
        render_inline(described_class.new(:pay_gross, 10000))
      ).to have_text(
        "$100.00"
      )
    end
  end

  describe "#net_pay_amount" do
    it "renders with valid amount" do
      expect(
        render_inline(described_class.new(:net_pay_amount, 10000))
      ).to have_text(
        "$100.00"
      )
    end
  end

  describe "#number_of_hours_worked" do
    it "renders with valid hours" do
      expect(
        render_inline(described_class.new(:number_of_hours_worked, 20))
      ).to have_text(
        "20.0 hours"
      )
    end
  end

  describe "#deduction" do
    it "renders with valid data" do
      expect(
        render_inline(described_class.new(:deduction, "health_insurance", "post_tax", 10000))
      ).to have_text(/Deduction: Health insurance \(post-tax\)\s+\$100\.00/)
    end
  end

  describe "#direct_deposit_account" do
    it "renders the applicant label and the bare last four value by default" do
      component = render_inline(described_class.new(:direct_deposit_account, "1234"))
      expect(component).to have_text(I18n.t("cbv.payment_details.show.deposit_accounts.direct_deposit_account.applicant.label"))
      expect(component).to have_text("1234")
    end

    it "renders the numbered applicant label when an index is given" do
      expect(
        render_inline(described_class.new(:direct_deposit_account, "1234", 2))
      ).to have_text(I18n.t("cbv.payment_details.show.deposit_accounts.direct_deposit_account.applicant.label_numbered", number: 2))
    end

    it "renders the longer caseworker label when is_caseworker is true" do
      component = render_inline(described_class.new(:direct_deposit_account, "1234", nil, true))
      expect(component).to have_text(I18n.t("cbv.payment_details.show.deposit_accounts.direct_deposit_account.caseworker.label"))
    end
  end

  describe "#payout_card_account" do
    it "renders the applicant label and the bare last four value by default" do
      component = render_inline(described_class.new(:payout_card_account, "5678"))
      expect(component).to have_text(I18n.t("cbv.payment_details.show.deposit_accounts.payout_card_account.applicant.label"))
      expect(component).to have_text("5678")
    end

    it "renders the numbered caseworker label when an index and is_caseworker are given" do
      expect(
        render_inline(described_class.new(:payout_card_account, "5678", 3, true))
      ).to have_text(I18n.t("cbv.payment_details.show.deposit_accounts.payout_card_account.caseworker.label_numbered", number: 3))
    end
  end

  describe "#no_deposit_accounts" do
    it "renders the no-accounts label" do
      expect(
        render_inline(described_class.new(:no_deposit_accounts))
      ).to have_text(I18n.t("cbv.payment_details.show.deposit_accounts.none"))
    end
  end

  describe "#pay_gross_ytd" do
    it "renders with valid amount" do
      expect(
        render_inline(described_class.new(:pay_gross_ytd, 10000))
      ).to have_text(
        "$100.00"
      )
    end
  end

  describe "#employment_start_date" do
    it "renders with valid date" do
      expect(
        render_inline(described_class.new(:employment_start_date, "2024-01-01"))
      ).to have_text(
        "January 1, 2024"
      )
    end

    it "renders N/A for nil date" do
      expect(
        render_inline(described_class.new(:employment_start_date, nil))
      ).to have_text("N/A")
    end
  end

  describe "#employment_end_date" do
    it "renders with valid date" do
      expect(
        render_inline(described_class.new(:employment_end_date, "2024-01-01"))
      ).to have_text(
        "January 1, 2024"
      )
    end

    it "renders N/A for nil date" do
      expect(
        render_inline(described_class.new(:employment_end_date, nil))
      ).to have_text("N/A")
    end
  end

  describe "#employment_status" do
    it "renders with valid status" do
      expect(
        render_inline(described_class.new(:employment_status, "employed"))
      ).to have_text(
        "Employed"
      )
    end

    it "renders N/A for nil status" do
      expect(
        render_inline(described_class.new(:employment_status, nil))
      ).to have_text("N/A")
    end
  end

  describe "#pay_frequency" do
    it "renders with valid frequency" do
      expect(
        render_inline(described_class.new(:pay_frequency, "biweekly"))
      ).to have_text(
        "Bi-weekly"
      )
    end

    it "renders N/A for nil frequency" do
      expect(
        render_inline(described_class.new(:pay_frequency, nil))
      ).to have_text("N/A")
    end
  end

  describe "#hourly_rate" do
    it "renders with valid data" do
      expect(
        render_inline(described_class.new(:hourly_rate, 10000, "hourly"))
      ).to have_text(
        "$100.00 Hourly"
      )
    end

    it "renders helpful text when null amount or unit" do
      expect(render_inline(described_class.new(:hourly_rate, nil, "hourly"))
      ).to have_text("Rate not available.")
      expect(render_inline(described_class.new(:hourly_rate, " ", "hourly"))
      ).to have_text("Rate not available.")
      expect(render_inline(described_class.new(:hourly_rate, "20.00", ""))
      ).to have_text("Rate not available.")
    end

    it "does not replace zero amount with help text" do
      expect(render_inline(described_class.new(:hourly_rate, "0", "hourly"))
      ).to have_text("0.00")
      expect(render_inline(described_class.new(:hourly_rate, "0.00", "annually"))
      ).to have_text("0 annually")
    end
  end

  describe "#employer_phone" do
    it "renders an E.164 US number (as Pinwheel sends it) without the country code" do
      expect(
        render_inline(described_class.new(:employer_phone, "+19876543211"))
      ).to have_text("987-654-3211", exact: false).and have_no_text("+1")
    end

    it "renders a bare ten-digit number the same way" do
      expect(
        render_inline(described_class.new(:employer_phone, "9876543211"))
      ).to have_text("987-654-3211")
    end

    it "renders a number it cannot read as a US number as received" do
      expect(
        render_inline(described_class.new(:employer_phone, "+442071838750"))
      ).to have_text("+442071838750")
    end

    it "renders N/A for a blank phone number" do
      expect(
        render_inline(described_class.new(:employer_phone, ""))
      ).to have_text("N/A")
    end

    it "renders N/A for nil phone number" do
      expect(
        render_inline(described_class.new(:employer_phone, nil))
      ).to have_text("N/A")
    end
  end

  describe "#employer_address" do
    it "renders with valid address" do
      expect(
        render_inline(described_class.new(:employer_address, "742 Evergreen Terrace"))
      ).to have_text(
        "742 Evergreen Terrace"
      )
    end

    it "renders N/A for nil address" do
      expect(
        render_inline(described_class.new(:employer_address, nil))
      ).to have_text("N/A")
    end
  end

  describe "highlighting" do
    it "highlights text when highlight: true" do
      expect(render_inline(described_class.new(:employer_address, "742 Evergreen Terrace")).to_html).not_to include("cbv-row-highlight")
      expect(render_inline(described_class.new(:employer_address, "742 Evergreen Terrace", highlight: true)).to_html).to include("cbv-row-highlight")
    end
  end
end
