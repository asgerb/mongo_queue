class RecordJob < ApplicationJob
  def perform(value)
    PERFORMED << value
  end
end
