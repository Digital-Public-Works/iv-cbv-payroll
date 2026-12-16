module Aggregators
  class AccountReportService
    class ValidationResult
      attr_reader :account_report, :errors

      def initialize(account_report:, valid:, errors:)
        @account_report = account_report
        @valid = valid
        @errors = errors
      end

      def valid?
        @valid
      end

      def error_messages
        errors.full_messages.join(", ")
      end
    end

    def initialize(report, payroll_account)
      @report = report
      @payroll_account = payroll_account
    end

    def validate
      account_report = @report.find_account_report(@payroll_account.aggregator_account_id)

      begin
        @cbv_flow = CbvFlow.find(@payroll_account.cbv_flow_id)
        # Track all the attempts so that we can alert on % that fail
        NewRelic::EventLogger.track(TrackEvent::ApplicantReportAttemptedUsefulRequirements, {
          time: Time.current.to_i,
          cbv_applicant_id: @cbv_flow&.cbv_applicant_id,
          cbv_flow_id: @payroll_account.cbv_flow_id,
          client_agency_id: @cbv_flow&.client_agency_id,
          device_id: @cbv_flow&.device_id,
          invitation_id: @cbv_flow&.cbv_flow_invitation_id
        })
      rescue => e
        log.error "Failed to send New Relic notification: #{e}"
      end

      # log the hours event to mixpanel here since we have all the data
      log_report_hours_to_mixpanel(account_report)

      valid = account_report.valid?(:useful_report)

      unless valid
        @cbv_flow = CbvFlow.find(@payroll_account.cbv_flow_id) if !@cbv_flow.present?

        NewRelic::EventLogger.track(TrackEvent::ApplicantReportFailedUsefulRequirements, {
          time: Time.current.to_i,
          cbv_applicant_id: @cbv_flow&.cbv_applicant_id,
          cbv_flow_id: @payroll_account.cbv_flow_id,
          client_agency_id: @cbv_flow&.client_agency_id,
          device_id: @cbv_flow&.device_id,
          invitation_id: @cbv_flow&.cbv_flow_invitation_id,
          errors: account_report.errors.full_messages.join(", ")
        })
      end

      ValidationResult.new(
        account_report: account_report,
        valid: valid,
        errors: account_report.errors
      )
    end

    private
    def log_report_hours_to_mixpanel(account_report)
      paystubs = account_report&.paystubs || []
      # @cbv_flow is normally set by #validate; find_by so a missing flow doesn't stop the event.
      @cbv_flow ||= CbvFlow.find_by(id: @payroll_account.cbv_flow_id)

      GenericEventTracker.new.track(TrackEvent::ArgyleReportHours, nil, {
        time: Time.now.to_i,
        cbv_applicant_id: @cbv_flow&.cbv_applicant_id,
        total_paystubs: paystubs.size,
        paystubs_with_argyle_hours_null: paystubs.count { |paystub| paystub&.hours.nil? }
      })
    end
  end
end
