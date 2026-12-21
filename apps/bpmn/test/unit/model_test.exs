defmodule SetmyInfo.Bpmn.ModelTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Bpmn.Model

    @xml """
    <?xml version="1.0" encoding="UTF-8"?>
    <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL"
                      xmlns:zeebe="http://camunda.org/schema/zeebe/1.0"
                      xmlns:camunda="http://camunda.org/schema/1.0/bpmn">
      <bpmn:process id="order" name="Order">
        <bpmn:userTask id="Review" name="Review">
          <bpmn:extensionElements>
            <zeebe:assignmentDefinition assignee="=${owner}" candidateGroups="user, admin"/>
            <camunda:formData>
              <camunda:formField id="approved" label="Approved" type="boolean" defaultValue="true"/>
            </camunda:formData>
          </bpmn:extensionElements>
        </bpmn:userTask>
        <bpmn:serviceTask id="Run" name="Run">
          <bpmn:extensionElements>
            <zeebe:taskDefinition type="cli" retries="2"/>
            <zeebe:taskHeaders>
              <zeebe:header key="command" value="git"/>
            </zeebe:taskHeaders>
          </bpmn:extensionElements>
        </bpmn:serviceTask>
      </bpmn:process>
    </bpmn:definitions>
    """

    test "reads the process, its service and user tasks" do
        assert {:ok, %Model{process_id: "order", name: "Order"} = model} = Model.parse(@xml)
        assert Model.service_task_ids(model) == ["Run"]

        run = Model.task(model, "Run")
        assert run.kind == :service
        assert run.worker == "cli"
        assert run.retries == 2
        assert run.headers["command"] == "git"

        review = Model.task(model, "Review")
        assert review.kind == :user
        assert review.assignee == "${owner}"
        assert review.candidate_roles == ["user", "admin"]
        assert [%{"id" => "approved", "type" => "boolean", "default" => "true"}] = review.form
    end

    test "refuses a DTD" do
        xml = ~s(<?xml version="1.0"?><!DOCTYPE x [<!ENTITY e "e">]><definitions/>)
        assert {:error, _reason} = Model.parse(xml)
    end

    test "refuses what is not XML" do
        assert {:error, _reason} = Model.parse("not xml")
    end
end
