require 'rails_helper'

RSpec.describe Aggregators::ResponseObjects::Paystub, type: :model do
  describe '.from_pinwheel' do
    let(:pinwheel_response) do
        {
          "account_id" => "12345",
          "gross_pay_amount" => 500023,
          "net_pay_amount" => 400045,
          "gross_pay_ytd" => 2000067,
          "pay_period_start" => "2023-01-01",
          "pay_period_end" => "2023-01-15",
          "pay_date" => "2023-01-20",
          "earnings" => [
            { "amount" => 380720, "category" => "salary", "hours" => 80, "name" => "Regular", "rate" => 4759 }
          ],
          "deductions" => [
            { "category" => "tax", "amount" => 50089 },
            { "category" => "insurance", "amount" => 10012 }
          ]
        }
      end


    it 'creates a Paystub object from pinwheel response' do
      paystub = described_class.from_pinwheel(pinwheel_response)

      expect(paystub.account_id).to eq("12345")
      expect(paystub.gross_pay_amount).to eq(500023)
      expect(paystub.net_pay_amount).to eq(400045)
      expect(paystub.gross_pay_ytd).to eq(2000067)
      expect(paystub.pay_period_start).to eq("2023-01-01")
      expect(paystub.pay_period_end).to eq("2023-01-15")
      expect(paystub.pay_date).to eq("2023-01-20")
      expect(paystub.deductions.size).to eq(2)
      expect(paystub.deductions.first.category).to eq("tax")
      expect(paystub.deductions.first.amount).to eq(50089)
      expect(paystub.earnings.first.amount).to eq(380720)
      expect(paystub.earnings.first.category).to eq("salary")
      expect(paystub.earnings.first.hours).to eq(80)
      expect(paystub.earnings.first.name).to eq("Regular")
      expect(paystub.earnings.first.rate).to eq(4759)
    end

    it 'logs paystub to MixPanel when parsing' do
      tracker_instance = instance_double(GenericEventTracker)
      allow(GenericEventTracker).to receive(:new).and_return(tracker_instance)

      expect(tracker_instance)
        .to receive(:track)
        .with("PinwheelPaystubHours", nil, include(
          time: anything,
          gross_pay_sum: 80.0,
          cbv_applicant_id: 123
        )).once

      paystub = described_class.from_pinwheel(pinwheel_response, log_hours_to_mixpanel: true, cbv_applicant_id: 123)
    end

    it 'does not log paystub hours unless asked to' do
      allow(GenericEventTracker).to receive(:new)

      described_class.from_pinwheel(pinwheel_response)

      expect(GenericEventTracker).not_to have_received(:new)
    end

    it 'sends an error to New Relic when it cannot send to MixPanel' do
      tracker_instance = instance_double(GenericEventTracker)
      allow(GenericEventTracker).to receive(:new).and_raise(RuntimeError, "Test error")
      allow(NewRelic::Agent).to receive(:notice_error)

      paystub = described_class.from_pinwheel(pinwheel_response, log_hours_to_mixpanel: true)

      expect(NewRelic::Agent).to have_received(:notice_error)
                                   .with(kind_of(RuntimeError))
    end

    it 'populates payroll_document_id from the document object in Pinwheel response' do
      response = pinwheel_response.merge(
        "document" => {
          "id" => "doc-123",
          "download_url" => "https://example.com/paystub.pdf"
        }
      )
      paystub = described_class.from_pinwheel(response)
      expect(paystub.payroll_document_id).to eq("doc-123")
    end

    it 'leaves payroll_document_id nil when document is missing' do
      paystub = described_class.from_pinwheel(pinwheel_response)
      expect(paystub.payroll_document_id).to be_nil
    end
  end

  describe '.from_argyle' do
    let(:argyle_response) do
      {
        "account" => "67890",
        "gross_pay" => "6000.34",
        "net_pay" => "4800.56",
        "gross_pay_ytd" => "24000.78",
        "paystub_period" => { "start_date" => "2023-01-01", "end_date" => "2023-01-15" },
        "paystub_date" => "2023-01-20",
        "hours" => 80,
        "gross_pay_list" => [
          {
            "name" => "Regular",
            "type" => "base",
            "start_date" => "2025-02-10",
            "end_date" => "2025-02-24",
            "rate" => "23.1599",
            "hours" => "65.5861",
            "amount" => "1518.97",
            "hours_ytd" => "342.1600",
            "amount_ytd" => "7924.45"
          }
        ],
        "deduction_list" => [
          { "name" => "tax", "amount" => "600.90" },
          { "name" => "insurance", "amount" => "120.34" }
        ]
      }
    end

    it 'creates a Paystub object from argyle response' do
      paystub = described_class.from_argyle(argyle_response)

      expect(paystub.account_id).to eq("67890")
      expect(paystub.gross_pay_amount).to eq(600034)
      expect(paystub.net_pay_amount).to eq(480056)
      expect(paystub.gross_pay_ytd).to eq(2400078)
      expect(paystub.pay_period_start).to eq("2023-01-01")
      expect(paystub.pay_period_end).to eq("2023-01-15")
      expect(paystub.pay_date).to eq("2023-01-20")
      expect(paystub.deductions.size).to eq(2)
      expect(paystub.deductions.first.category).to eq("tax")
      expect(paystub.deductions.first.amount).to eq(60090)
      expect(paystub.earnings.first.amount).to eq(151897)
      expect(paystub.earnings.first.rate).to eq("23.1599")
      expect(paystub.earnings.first.hours).to eq("65.5861")
      expect(paystub.earnings.first.category).to eq("base")
      expect(paystub.earnings.first.name).to eq("Regular")
    end

    # Argyle amounts that aren't a plain "1234.56" string: these used to come out
    # wrong (e.g. "12.5" as $12.05, "-0.50" as +$0.50) or stop the report.
    context 'with amounts that are not plain two-decimal strings' do
      let(:response) do
        argyle_response.merge(
          "gross_pay" => "1,234.5",
          "net_pay" => "1000",
          "gross_pay_ytd" => 2400.78,
          "gross_pay_list" => [
            argyle_response["gross_pay_list"].first.merge("amount" => "12.505"),
            argyle_response["gross_pay_list"].first.merge("name" => "Reversal", "amount" => "-0.50")
          ],
          "deduction_list" => [
            { "name" => "Refund", "amount" => "-12.50" },
            { "name" => "Accounting refund", "amount" => "(1,234.56)" },
            { "name" => "Memo", "amount" => "N/A" },
            { "name" => "Blank", "amount" => "" },
            { "name" => "Missing", "amount" => nil }
          ]
        )
      end

      it 'reads each amount as the right number of cents' do
        paystub = described_class.from_argyle(response)

        expect(paystub.gross_pay_amount).to eq(123450)
        expect(paystub.net_pay_amount).to eq(100000)
        expect(paystub.gross_pay_ytd).to eq(240078)
        expect(paystub.earnings.map(&:amount)).to eq([ 1251, -50 ])
        expect(paystub.deductions.map(&:amount)).to eq([ -1250, -123456, nil, nil, nil ])
      end
    end

    it 'populates payroll_document_id when the field is present' do
      response = argyle_response.merge("payroll_document" => "doc-abc-123")
      paystub = described_class.from_argyle(response)
      expect(paystub.payroll_document_id).to eq("doc-abc-123")
    end

    it 'leaves payroll_document_id nil when the field is missing' do
      paystub = described_class.from_argyle(argyle_response)
      expect(paystub.payroll_document_id).to be_nil
    end

    it 'logs paystub to MixPanel when parsing' do
      tracker_instance = instance_double(GenericEventTracker)
      allow(GenericEventTracker).to receive(:new).and_return(tracker_instance)

      expect(tracker_instance)
        .to receive(:track)
        .with("ArgylePaystubHours", nil, include(
          time: anything,
          argyle_total_hours: 80.0,
          gross_pay_sum: 65.5861,
          synthetic_total_hours: 65.5861,
          argyle_total_hours_matches_synthetic: false,
          argyle_hours_null: false,
          cbv_applicant_id: 123
        )).once

      paystub = described_class.from_argyle(argyle_response, log_hours_to_mixpanel: true, cbv_applicant_id: 123)
    end

    it 'does not log paystub hours unless asked to' do
      allow(GenericEventTracker).to receive(:new)

      described_class.from_argyle(argyle_response)

      expect(GenericEventTracker).not_to have_received(:new)
    end

    it 'sends an error to New Relic when it cannot send to MixPanel' do
      tracker_instance = instance_double(GenericEventTracker)
      allow(GenericEventTracker).to receive(:new).and_raise(RuntimeError, "Test error")
      allow(NewRelic::Agent).to receive(:notice_error)

      paystub = described_class.from_argyle(argyle_response, log_hours_to_mixpanel: true)

      expect(NewRelic::Agent).to have_received(:notice_error)
                                   .with(kind_of(RuntimeError))
    end

    context 'with realistic USDS employee data structure' do
      let(:argyle_response) do
        {
          "account" => "67890",
          "gross_pay" => "6000.34",
          "net_pay" => "4800.56",
          "gross_pay_ytd" => "24000.78",
          "paystub_period" => { "start_date" => "2023-01-01", "end_date" => "2023-01-15" },
          "paystub_date" => "2023-01-20",
          "hours" => 0,
          "gross_pay_list" => [
              {
                "name" => "REGULAR PAY",
                "type" => "base",
                "start_date" => nil,
                "end_date" => nil,
                "rate" => nil,
                "hours" => "80.0000",
                "amount" => "2000.00", # Redacted, made up
                "hours_ytd" => nil,
                "amount_ytd" => nil
              },
              {
                "name" => "REGULAR PAY",
                "type" => "base",
                "start_date" => nil,
                "end_date" => nil,
                "rate" => nil,
                "hours" => "0.0000",
                "amount" => "0.00",
                "hours_ytd" => nil,
                "amount_ytd" => nil
              }
          ],
          "deduction_list" => [
            { "name" => "tax", "amount" => "600.90" },
            { "name" => "insurance", "amount" => "120.34" }
          ]
        }
      end

      it 'creates a Paystub object from argyle response' do
        paystub = described_class.from_argyle(argyle_response)

        expect(paystub.hours).to eq(80)
      end
    end

    context 'when synthetic hours and full argyle hours match within tolerance' do
      let(:argyle_response) do
        {
          "account" => "67890",
          "gross_pay" => "6000.34",
          "net_pay" => "4800.56",
          "gross_pay_ytd" => "24000.78",
          "paystub_period" => { "start_date" => "2023-01-01", "end_date" => "2023-01-15" },
          "paystub_date" => "2023-01-20",
          "hours" => 80,
          "gross_pay_list" => [
            {
              "name" => "Regular",
              "type" => "base",
              "start_date" => "2025-02-10",
              "end_date" => "2025-02-24",
              "rate" => "23.1599",
              "hours" => "80.0099",
              "amount" => "1518.97",
              "hours_ytd" => "342.1600",
              "amount_ytd" => "7924.45"
            }
          ],
          "deduction_list" => [
            { "name" => "tax", "amount" => "600.90" },
            { "name" => "insurance", "amount" => "120.34" }
          ]
        }
      end

      it 'logs paystub to MixPanel with argyle_total_hours_matches_synthetic true' do
        tracker_instance = instance_double(GenericEventTracker)
        allow(GenericEventTracker).to receive(:new).and_return(tracker_instance)

        expect(tracker_instance)
          .to receive(:track)
                .with("ArgylePaystubHours", nil, include(
                  time: anything,
                  argyle_total_hours: 80.0,
                  gross_pay_sum: 80.0099,
                  synthetic_total_hours: 80.0099,
                  argyle_total_hours_matches_synthetic: true,
                  argyle_hours_null: false
                )).once

        paystub = described_class.from_argyle(argyle_response, log_hours_to_mixpanel: true)
      end
    end

    context 'direct deposit accounts' do
      let(:base_argyle_response) do
        {
          "account" => "67890",
          "gross_pay" => "6000.34",
          "net_pay" => "4800.56",
          "gross_pay_ytd" => "24000.78",
          "paystub_period" => { "start_date" => "2023-01-01", "end_date" => "2023-01-15" },
          "paystub_date" => "2023-01-20",
          "hours" => 80,
          "gross_pay_list" => [
            {
              "name" => "Regular", "type" => "base", "start_date" => "2025-02-10",
              "end_date" => "2025-02-24", "rate" => "23.1599", "hours" => "65.5861",
              "amount" => "1518.97", "hours_ytd" => "342.1600", "amount_ytd" => "7924.45"
            }
          ],
          "deduction_list" => []
        }
      end

      it 'extracts last 4 from a single destination' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => { "account_number" => "xxxxxx1111" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([ "1111" ])
      end

      it 'extracts last 4 from multiple destinations, preserving order' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => { "account_number" => "xxxxxx1111" } },
            { "ach_deposit_account" => { "account_number" => "xxxxxxxxxx2222" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([ "1111", "2222" ])
      end

      it 'returns an empty array when destinations key is missing' do
        paystub = described_class.from_argyle(base_argyle_response)

        expect(paystub.direct_deposit_accounts).to eq([])
      end

      it 'returns an empty array when destinations is an empty array' do
        response = base_argyle_response.merge("destinations" => [])
        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([])
      end

      it 'skips destinations with no ach_deposit_account' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => nil },
            { "ach_deposit_account" => { "account_number" => "xxxxxx9999" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([ "9999" ])
      end

      it 'skips destinations whose account_number has no digits' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => { "account_number" => "xxxxxx" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([])
      end

      it 'handles an unmasked account_number by taking the last 4 digits' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => { "account_number" => "987654321" } }
          ]
        )
        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([ "4321" ])
      end

      it 'does not treat payout card destinations as direct deposit accounts' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "card" => { "card_number" => "xxxxxxxx5678" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([])
      end
    end

    context 'payout card accounts' do
      let(:base_argyle_response) do
        {
          "account" => "67890",
          "gross_pay" => "6000.34",
          "net_pay" => "4800.56",
          "gross_pay_ytd" => "24000.78",
          "paystub_period" => { "start_date" => "2023-01-01", "end_date" => "2023-01-15" },
          "paystub_date" => "2023-01-20",
          "hours" => 80,
          "gross_pay_list" => [],
          "deduction_list" => []
        }
      end

      it 'extracts last 4 from a card destination' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "card" => { "card_number" => "xxxxxxxx5678" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.payout_card_accounts).to eq([ "5678" ])
      end

      it 'extracts last 4 from multiple card destinations, preserving order' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "card" => { "card_number" => "xxxx5678" } },
            { "card" => { "card_number" => "6789" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.payout_card_accounts).to eq([ "5678", "6789" ])
      end

      it 'keeps direct deposit and payout card destinations separate' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => { "account_number" => "xxxxxx1111" } },
            { "card" => { "card_number" => "xxxxxxxx5678" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.direct_deposit_accounts).to eq([ "1111" ])
        expect(paystub.payout_card_accounts).to eq([ "5678" ])
      end

      it 'returns an empty array when there are no card destinations' do
        response = base_argyle_response.merge(
          "destinations" => [
            { "ach_deposit_account" => { "account_number" => "xxxxxx1111" } }
          ]
        )

        paystub = described_class.from_argyle(response)

        expect(paystub.payout_card_accounts).to eq([])
      end
    end
  end
end
