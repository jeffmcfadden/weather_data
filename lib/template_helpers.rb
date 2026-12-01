def render_daily_summary(date:)
  dy = date.year.to_s
  dm = date.month.to_s.rjust(2, '0')
  dd = date.day.to_s.rjust(2, '0')

  daily_summary = DailySummary.new(date: date)

  daily_summary_path = File.join(SITE_DIR, dy, dm, "#{dy}-#{dm}-#{dd}.html")
  daily_summary_template = File.open(File.join(SITE_DIR, "templates", "daily_summary.html.erb")).read

  rendered = ERB.new(daily_summary_template, trim_mode: "-").result_with_hash(
    daily_summary: daily_summary,
    metric_table: render_metric_table(daily_summary: daily_summary)
  )

  FileUtils.mkdir_p File.join(SITE_DIR, dy, dm)
  File.open(daily_summary_path, 'w') do |f|
    f.write(rendered)
  end
end

def render_metric_table(daily_summary:, current_values: nil)
  template = File.read(File.join(SITE_DIR, "templates", "metric_table.html.erb"))
  metrics = daily_summary.observed_metrics
  if current_values.nil?
    priority = %i[temp_f dewpoint_f humidity_pct]
    temperature, dewpoint, humidity = priority.map { |id| metrics.find { |metric| metric.id == id } }
    metrics = [temperature, :daily_rain, dewpoint, humidity].compact +
      metrics.reject { |metric| priority.include?(metric.id) }
  end

  ERB.new(template, trim_mode: "-").result_with_hash(
    daily_summary: daily_summary,
    current_values: current_values,
    metrics: metrics
  )
end

def render_current_conditions
  now = Time.now
  today = now.to_date
  observations_path = ObservationsLoader.path_for_date(today)

  observations = File.open(observations_path) do |f|
    ObservationsLoader.new(metrics: METRICS).load(f).observations
  end

  daily_summary = DailySummary.new(date: today, observations: observations)
  current_conditions = observations.max_by(&:observed_at)

  temperature = Metric.find(:temp_f)

  # Write the current conditions to index.html
  template = File.open(File.join(SITE_DIR, "templates", "index.html.erb")).read

  template_locals = current_conditions.metric_observations.map { |mo|
    [mo.metric.id, mo.value]
  }.to_h

  template_locals[:metric_table] = render_metric_table(daily_summary: daily_summary, current_values: template_locals)
  template_locals[:ts] = now.to_i
  template_locals[:current_datetime] = current_conditions.observed_at.strftime('%Y-%m-%d %H:%M')
  template_locals[:daily_high] = daily_summary.max_value(metric: temperature)
  template_locals[:daily_low] = daily_summary.min_value(metric: temperature)
  # The collector stores cumulative dailyrainin in the legacy rain_hourly_in column.
  template_locals[:daily_rain] = template_locals[:rain_hourly_in]

  # Yesterday, for links.
  yesterday = today - 1
  yesterdays_formatted_date = yesterday.strftime("%B %-d, %Y")
  yesterdays_summary_url = "/#{yesterday.strftime('%Y/%m/%Y-%m-%d')}.html"

  template_locals[:yesterdays_formatted_date] = yesterdays_formatted_date
  template_locals[:yesterdays_summary_url] = yesterdays_summary_url

  other_years_summaries = (BEGINNING_OF_OBSERVATIONS.year...today.year).filter_map do |year|
    next unless Date.valid_date?(year, today.month, today.day)

    DailySummary.new(date: Date.new(year, today.month, today.day))
  end

  rendered = ERB.new(template, trim_mode: "-").result_with_hash(
    template_locals.merge(other_years_summaries: other_years_summaries)
  )

  File.open(File.join(SITE_DIR, "index.html"), 'w') do |f|
    f.write(rendered)
  end

  # Now let's generate a plot of today's temperature
  render_simple_metric_graph(metric: Metric.find(:temp_f),
                             output_name: "temperature_today.png",
                             observations_path: observations_path,
                             line_color: "purple")

  render_simple_metric_graph(metric: Metric.find(:dewpoint_f),
                             output_name: "dewpoint_today.png",
                             observations_path: observations_path,
                             label: "Dewpoint (°F)")

  # And the solar radiation
  render_simple_metric_graph(metric: Metric.find(:solar_radiation_wm2),
                             output_name: "solar_radiation_today.png",
                             observations_path: observations_path,
                             line_color: "orange")

  unless template_locals[:daily_rain].nil?
    render_simple_metric_graph(metric: Metric.find(:rain_hourly_in),
                               output_name: "rainfall_today.png",
                               observations_path: observations_path,
                               label: "Daily Rainfall (in)",
                               y_range: "[0:*]")
  end
end
