defmodule SetmyInfo.Bpmn.Actor do
    @moduledoc """
    Who calls the engine: the subject, the tenant and the roles of the
    caller's token, and whether the caller administers the tenant's
    processes. The engine knows nothing of JWT; the service builds the actor
    from its principal (`SetmyInfo.BpmnStarter.actor/2`).

    Every call is limited to `tenant_id`: a tenant never sees or changes
    another tenant's definitions, instances, steps or tasks. Definitions
    deployed from the service's own files (`tenant_id` `nil`) are shared:
    every tenant starts its own instances of them.

    | Who        | May                                                                  |
    |------------|----------------------------------------------------------------------|
    | any actor  | list definitions, start instances, see the instances it started, its tasks |
    | admin      | all of the tenant's instances and tasks, suspend, resume, terminate, retry, deploy |
    """

    @enforce_keys [:tenant_id]
    defstruct subject: nil, tenant_id: nil, roles: [], admin: false

    @type t :: %__MODULE__{
            subject: String.t() | nil,
            tenant_id: String.t(),
            roles: [String.t()],
            admin: boolean()
          }
end
