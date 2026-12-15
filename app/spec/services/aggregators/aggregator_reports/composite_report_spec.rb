require 'rails_helper'

RSpec.describe Aggregators::AggregatorReports::CompositeReport, type: :service do
  let(:pinwheel_report) { build(:pinwheel_report, :with_pinwheel_account) }
  let(:argyle_report) { build(:argyle_report, :with_argyle_account) }

  describe '#initialize' do
    subject do
      described_class.new(
        [ pinwheel_report, argyle_report ],
        days_to_fetch_for_w2: 90,
        days_to_fetch_for_gig: 90
      )
    end

    it 'merges identities from both reports' do
      expect(subject.identities.length).to be(2)
      expect(subject.identities).to all(be_a(Aggregators::ResponseObjects::Identity))
      expect(subject.identities.map(&:account_id)).to contain_exactly('account1', 'argyle_report1')
    end

    it 'merges incomes from both reports' do
      expect(subject.incomes.length).to be(2)
      expect(subject.incomes).to all(be_a(Aggregators::ResponseObjects::Income))
      expect(subject.incomes.map(&:account_id)).to contain_exactly('account1', 'argyle_report1')
    end

    it 'merges employments from both reports' do
      expect(subject.employments.length).to be(2)
      expect(subject.employments).to all(be_a(Aggregators::ResponseObjects::Employment))
      expect(subject.employments.map(&:account_id)).to contain_exactly('account1', 'argyle_report1')
      expect(subject.employments.map(&:employer_name)).to contain_exactly('ACME Corp.', 'Argyle Test Corp.')
    end

    it 'merges gigs from both reports' do
      pinwheel_report.gigs = [ Aggregators::ResponseObjects::Gig.new(account_id: "account1") ]
      argyle_report.gigs = [
        Aggregators::ResponseObjects::Gig.new(account_id: "argyle_report1"),
        Aggregators::ResponseObjects::Gig.new(account_id: "argyle_report1")
      ]

      expect(subject.gigs.map(&:account_id)).to contain_exactly("account1", "argyle_report1", "argyle_report1")
      expect(subject.find_account_report("account1").gigs.length).to be(1)
      expect(subject.find_account_report("argyle_report1").gigs.length).to be(2)
    end

    it 'merges paystubs from both reports' do
      expect(subject.paystubs.length).to be(4)
      expect(subject.paystubs).to all(be_a(Aggregators::ResponseObjects::Paystub))
      expect(subject.paystubs.filter { |d| d.account_id == "account1" }.length).to be(2)
      expect(subject.paystubs.filter { |d| d.account_id == "argyle_report1" }.length).to be(2)
    end

    it 'returns correct summarize_by_employer' do
      expect(subject.summarize_by_employer["argyle_report1"][:total]).to eq(1000.00)
      expect(subject.summarize_by_employer["argyle_report1"][:has_employment_data]).to be(true)
      expect(subject.summarize_by_employer["argyle_report1"][:has_income_data]).to be(true)
      expect(subject.summarize_by_employer["argyle_report1"][:has_identity_data]).to be(true)
      expect(subject.summarize_by_employer["account1"][:total]).to eq(2722.22)
      expect(subject.summarize_by_employer["account1"][:has_employment_data]).to be(true)
      expect(subject.summarize_by_employer["account1"][:has_income_data]).to be(true)
      expect(subject.summarize_by_employer["account1"][:has_identity_data]).to be(true)
    end

    context 'with mixed Pinwheel and Argyle accounts and multiple employments' do
      subject { described_class.new(reports) }

      let(:pinwheel_account) { PayrollAccount::Pinwheel.new(aggregator_account_id: "pin1") }
      let(:argyle_account) { PayrollAccount::Argyle.new(aggregator_account_id: "arg1") }

      let(:reports) do
        [
          Aggregators::AggregatorReports::AggregatorReport.new(payroll_accounts: [ pinwheel_account ]).tap do |r|
            r.identities = [ Aggregators::ResponseObjects::Identity.new(account_id: "pin1") ]
            r.employments = [ Aggregators::ResponseObjects::Employment.new(account_id: "pin1", employment_matching_id: 'any') ]
            r.paystubs = [
              Aggregators::ResponseObjects::Paystub.new(account_id: "pin1", employment_id: nil, gross_pay_amount: 100)
            ]
          end,
          Aggregators::AggregatorReports::AggregatorReport.new(payroll_accounts: [ argyle_account ]).tap do |r|
            r.identities = [ Aggregators::ResponseObjects::Identity.new(account_id: "arg1") ]
            r.employments = [ Aggregators::ResponseObjects::Employment.new(account_id: "arg1", employment_matching_id: 'emp1', start_date: '2021-01-01') ]
            r.paystubs = [
              Aggregators::ResponseObjects::Paystub.new(account_id: "arg1", employment_id: 'emp1', gross_pay_amount: 200),
              Aggregators::ResponseObjects::Paystub.new(account_id: "arg1", employment_id: 'emp2', gross_pay_amount: 999)
            ]
          end
        ]
      end


      it 'correctly applies filtering per account type' do
        # Stub necessary_jobs_succeeded? to avoid DB/webhook lookup
        allow(pinwheel_account).to receive(:job_succeeded?).and_return(true)
        allow(argyle_account).to receive(:job_succeeded?).and_return(true)

        summary = subject.summarize_by_employer

        # For Pinwheel account, it should NOT filter by employment_id
        expect(summary["pin1"][:paystubs].length).to eq(1)
        expect(summary["pin1"][:paystubs].first.gross_pay_amount).to eq(100)

        # For Argyle account, it SHOULD filter by employment_id ('emp1')
        expect(summary["arg1"][:paystubs].length).to eq(1)
        expect(summary["arg1"][:paystubs].first.gross_pay_amount).to eq(200)
      end
    end
  end
end
