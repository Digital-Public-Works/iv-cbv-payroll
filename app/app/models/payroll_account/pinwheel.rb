class PayrollAccount::Pinwheel < PayrollAccount
  JOBS_TO_WEBHOOK_EVENTS = {
    # Mapping of job name (in supported jobs) to the webhook event name that
    # signifies its completion.
    #
    # paystubs and shifts arrive in stages; only the event with sync status
    # 'complete' signifies completion
    "paystubs" => "paystubs.added",
    "employment" => "employment.added",
    "income" => "income.added",
    "identity" => "identity.added",
    "shifts" => "shifts.added"
  }

  PAYSTUBS_ADDED_EVENT = JOBS_TO_WEBHOOK_EVENTS["paystubs"]
  SYNC_COMPLETE = "complete"

  PAYSTUBS_MILESTONE_DAYS = {
    "paystubs.seven_days_synced" => 7,
    "paystubs.thirty_days_synced" => 30,
    "paystubs.ninety_days_synced" => 90,
    "paystubs.fully_synced" => Float::INFINITY
  }.freeze

  PAYSTUBS_EVENTS = [ PAYSTUBS_ADDED_EVENT, *PAYSTUBS_MILESTONE_DAYS.keys ].freeze

  # A pending job can take up to a day to report back, long after the
  # applicant has left, so we treat it the same as an error.
  PAYSTUBS_UNSUCCESSFUL_OUTCOMES = %w[error pending].freeze

  def has_fully_synced?
    paystubs_status != :in_progress &&
      shifts_synced? &&
      (supported_jobs.exclude?("employment") || find_webhook_event(JOBS_TO_WEBHOOK_EVENTS["employment"]).present?) &&
      (supported_jobs.exclude?("income") || find_webhook_event(JOBS_TO_WEBHOOK_EVENTS["income"]).present?) &&
      (supported_jobs.exclude?("identity") || find_webhook_event(JOBS_TO_WEBHOOK_EVENTS["identity"]).present?)
  end

  def job_succeeded?(job)
    job_status(job) == :succeeded
  end

  def job_status(job)
    return paystubs_status if job == "paystubs"

    if supported_jobs.exclude?(job)
      :unsupported
    elsif find_webhook_event(JOBS_TO_WEBHOOK_EVENTS[job], :success).present?
      :succeeded
    elsif find_webhook_event(JOBS_TO_WEBHOOK_EVENTS[job], :error).present?
      :failed
    else
      :in_progress
    end
  end

  def necessary_jobs_succeeded?
    job_succeeded?("paystubs") || (job_succeeded?("employment") && job_succeeded?("identity"))
  end

  def redact!
    # Do nothing, as Pinwheel does not support the deletion of data via API.
    touch(:redacted_at)
  end

  def one_to_one_employment_mapping?
    true
  end

  private

  # mark shift data complete once we get a 'success'
  def shifts_synced?
    return true if supported_jobs.exclude?("shifts")

    webhook_events.any? do |event|
      event.event_name == JOBS_TO_WEBHOOK_EVENTS["shifts"] &&
        (event.event_outcome != "success" || event.sync_status.blank? || event.sync_status == SYNC_COMPLETE)
    end
  end

  # we have gotten all paystubs when a paystubs.added with status 'complete' arrives
  def paystubs_status
    return :unsupported if supported_jobs.exclude?("paystubs")

    events = webhook_events.select { |event| event.event_name.in?(PAYSTUBS_EVENTS) }

    if paystubs_sync_completed?(events) || no_paystubs_found?(events)
      :succeeded
    elsif events.any? { |event| event.event_outcome.in?(PAYSTUBS_UNSUCCESSFUL_OUTCOMES) }
      paystubs_lookback_retrieved?(events) ? :succeeded : :failed
    else
      :in_progress
    end
  end

  def paystubs_sync_completed?(events)
    events.any? do |event|
      event.event_name == PAYSTUBS_ADDED_EVENT && event.event_outcome == "success" && event.sync_status == SYNC_COMPLETE
    end
  end

  def no_paystubs_found?(events)
    events.any? do |event|
      event.event_name == "paystubs.seven_days_synced" && event.event_outcome == "success" && event.item_count == 0
    end
  end

  def paystubs_lookback_retrieved?(events)
    events.any? { |event| event.event_outcome == "success" && paystubs_milestone_covers_lookback?(event.event_name) }
  end

  def paystubs_milestone_covers_lookback?(event_name)
    days = PAYSTUBS_MILESTONE_DAYS[event_name]
    days.present? && days >= paystubs_lookback_days
  end

  # longest pay period lookback
  def paystubs_lookback_days
    @paystubs_lookback_days ||=
      ClientAgencyConfig.instance[cbv_flow.client_agency_id]&.pay_income_days&.values&.compact&.max || Float::INFINITY
  end
end
