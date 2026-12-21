defmodule SetmyInfo.BpmnStarter.Participant do
    @moduledoc """
    The BPMN engine in the service's lifecycle (`SetmyInfo.Boot.Lifecycle`):
    preparing for a shutdown stops new instances and steps, a stop drains
    the running steps first, and the status shows what runs.

        {SetmyInfo.Boot.Lifecycle, otp_app: :my_service, participants: [SetmyInfo.BpmnStarter.Participant]}
    """

    @behaviour SetmyInfo.Boot.Lifecycle.Participant

    alias SetmyInfo.Bpmn

    @impl SetmyInfo.Boot.Lifecycle.Participant
    def name, do: "bpmn"

    @impl SetmyInfo.Boot.Lifecycle.Participant
    def prepare_shutdown, do: Bpmn.prepare_shutdown()

    @impl SetmyInfo.Boot.Lifecycle.Participant
    def cancel_shutdown, do: Bpmn.cancel_shutdown()

    @impl SetmyInfo.Boot.Lifecycle.Participant
    def drain(timeout), do: Bpmn.drain(timeout)

    @impl SetmyInfo.Boot.Lifecycle.Participant
    def status, do: Bpmn.status()
end
