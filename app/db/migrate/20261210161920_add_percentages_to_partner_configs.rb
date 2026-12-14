class AddPercentagesToPartnerConfigs < ActiveRecord::Migration[8.1]
  def change
    add_column :partner_configs, :percent_pinwheel, :integer, default: 0, null: false
    add_column :partner_configs, :percent_argyle, :integer, default: 100, null: false
  end
end
