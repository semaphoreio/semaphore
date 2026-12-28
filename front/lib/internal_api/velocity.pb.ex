defmodule InternalApi.Velocity.InitializeFlakyTestsFiltersRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          organization_id: String.t()
        }
  defstruct project_id: "", organization_id: ""

  field(:project_id, 1, type: :string)
  field(:organization_id, 2, type: :string)
end

defmodule InternalApi.Velocity.InitializeFlakyTestsFiltersResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          filters: [InternalApi.Velocity.FlakyTestsFilter.t()]
        }
  defstruct filters: []

  field(:filters, 1, repeated: true, type: InternalApi.Velocity.FlakyTestsFilter)
end

defmodule InternalApi.Velocity.ListFlakyTestsFiltersRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          organization_id: String.t()
        }
  defstruct project_id: "", organization_id: ""

  field(:project_id, 1, type: :string)
  field(:organization_id, 2, type: :string)
end

defmodule InternalApi.Velocity.ListFlakyTestsFiltersResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          filters: [InternalApi.Velocity.FlakyTestsFilter.t()]
        }
  defstruct filters: []

  field(:filters, 1, repeated: true, type: InternalApi.Velocity.FlakyTestsFilter)
end

defmodule InternalApi.Velocity.CreateFlakyTestsFilterRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          organization_id: String.t(),
          name: String.t(),
          value: String.t()
        }
  defstruct project_id: "", organization_id: "", name: "", value: ""

  field(:project_id, 1, type: :string)
  field(:organization_id, 2, type: :string)
  field(:name, 3, type: :string)
  field(:value, 4, type: :string)
end

defmodule InternalApi.Velocity.CreateFlakyTestsFilterResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          filter: InternalApi.Velocity.FlakyTestsFilter.t()
        }
  defstruct filter: nil

  field(:filter, 1, type: InternalApi.Velocity.FlakyTestsFilter)
end

defmodule InternalApi.Velocity.FlakyTestsFilter do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          project_id: String.t(),
          organization_id: String.t(),
          inserted_at: Google.Protobuf.Timestamp.t(),
          updated_at: Google.Protobuf.Timestamp.t(),
          name: String.t(),
          value: String.t()
        }
  defstruct id: "",
            project_id: "",
            organization_id: "",
            inserted_at: nil,
            updated_at: nil,
            name: "",
            value: ""

  field(:id, 1, type: :string)
  field(:project_id, 2, type: :string)
  field(:organization_id, 3, type: :string)
  field(:inserted_at, 4, type: Google.Protobuf.Timestamp)
  field(:updated_at, 5, type: Google.Protobuf.Timestamp)
  field(:name, 6, type: :string)
  field(:value, 7, type: :string)
end

defmodule InternalApi.Velocity.RemoveFlakyTestsFilterRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t()
        }
  defstruct id: ""

  field(:id, 1, type: :string)
end

defmodule InternalApi.Velocity.RemoveFlakyTestsFilterResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  defstruct []
end

defmodule InternalApi.Velocity.UpdateFlakyTestsFilterRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          value: String.t()
        }
  defstruct id: "", name: "", value: ""

  field(:id, 1, type: :string)
  field(:name, 2, type: :string)
  field(:value, 3, type: :string)
end

defmodule InternalApi.Velocity.UpdateFlakyTestsFilterResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          filter: InternalApi.Velocity.FlakyTestsFilter.t()
        }
  defstruct filter: nil

  field(:filter, 1, type: InternalApi.Velocity.FlakyTestsFilter)
end

defmodule InternalApi.Velocity.OrganizationHealthRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_ids: [String.t()],
          org_id: String.t(),
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t()
        }
  defstruct project_ids: [], org_id: "", from_date: nil, to_date: nil

  field(:project_ids, 1, repeated: true, type: :string)
  field(:org_id, 2, type: :string)
  field(:from_date, 3, type: Google.Protobuf.Timestamp)
  field(:to_date, 4, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.OrganizationHealthResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          health_metrics: [InternalApi.Velocity.ProjectHealthMetrics.t()]
        }
  defstruct health_metrics: []

  field(:health_metrics, 1, repeated: true, type: InternalApi.Velocity.ProjectHealthMetrics)
end

defmodule InternalApi.Velocity.ProjectHealthMetrics do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          project_name: String.t(),
          mean_time_to_recovery_seconds: integer,
          last_successful_run_at: Google.Protobuf.Timestamp.t(),
          default_branch: InternalApi.Velocity.Stats.t(),
          all_branches: InternalApi.Velocity.Stats.t(),
          parallelism: integer,
          deployments: integer
        }
  defstruct project_id: "",
            project_name: "",
            mean_time_to_recovery_seconds: 0,
            last_successful_run_at: nil,
            default_branch: nil,
            all_branches: nil,
            parallelism: 0,
            deployments: 0

  field(:project_id, 1, type: :string)
  field(:project_name, 2, type: :string)
  field(:mean_time_to_recovery_seconds, 3, type: :int32)
  field(:last_successful_run_at, 4, type: Google.Protobuf.Timestamp)
  field(:default_branch, 5, type: InternalApi.Velocity.Stats)
  field(:all_branches, 6, type: InternalApi.Velocity.Stats)
  field(:parallelism, 7, type: :int32)
  field(:deployments, 8, type: :int32)
end

defmodule InternalApi.Velocity.Stats do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          all_count: integer,
          passed_count: integer,
          failed_count: integer,
          avg_seconds: integer,
          avg_seconds_successful: integer,
          queue_time_seconds: integer,
          queue_time_seconds_successful: integer
        }
  defstruct all_count: 0,
            passed_count: 0,
            failed_count: 0,
            avg_seconds: 0,
            avg_seconds_successful: 0,
            queue_time_seconds: 0,
            queue_time_seconds_successful: 0

  field(:all_count, 1, type: :int32)
  field(:passed_count, 2, type: :int32)
  field(:failed_count, 3, type: :int32)
  field(:avg_seconds, 4, type: :int32)
  field(:avg_seconds_successful, 5, type: :int32)
  field(:queue_time_seconds, 6, type: :int32)
  field(:queue_time_seconds_successful, 7, type: :int32)
end

defmodule InternalApi.Velocity.DescribeDashboardItemRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t()
        }
  defstruct id: ""

  field(:id, 1, type: :string)
end

defmodule InternalApi.Velocity.DescribeDashboardItemResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          item: InternalApi.Velocity.DashboardItem.t()
        }
  defstruct item: nil

  field(:item, 1, type: InternalApi.Velocity.DashboardItem)
end

defmodule InternalApi.Velocity.DeleteDashboardItemRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t()
        }
  defstruct id: ""

  field(:id, 1, type: :string)
end

defmodule InternalApi.Velocity.DeleteDashboardItemResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  defstruct []
end

defmodule InternalApi.Velocity.DeleteMetricsDashboardRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t()
        }
  defstruct id: ""

  field(:id, 1, type: :string)
end

defmodule InternalApi.Velocity.DeleteMetricsDashboardResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  defstruct []
end

defmodule InternalApi.Velocity.ListMetricsDashboardsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t()
        }
  defstruct project_id: ""

  field(:project_id, 1, type: :string)
end

defmodule InternalApi.Velocity.ListMetricsDashboardsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          dashboards: [InternalApi.Velocity.MetricsDashboard.t()]
        }
  defstruct dashboards: []

  field(:dashboards, 1, repeated: true, type: InternalApi.Velocity.MetricsDashboard)
end

defmodule InternalApi.Velocity.DescribeMetricsDashboardRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t()
        }
  defstruct id: ""

  field(:id, 1, type: :string)
end

defmodule InternalApi.Velocity.DescribeMetricsDashboardResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          dashboard: InternalApi.Velocity.MetricsDashboard.t()
        }
  defstruct dashboard: nil

  field(:dashboard, 1, type: InternalApi.Velocity.MetricsDashboard)
end

defmodule InternalApi.Velocity.MetricsDashboard do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          project_id: String.t(),
          organization_id: String.t(),
          inserted_at: Google.Protobuf.Timestamp.t(),
          updated_at: Google.Protobuf.Timestamp.t(),
          items: [InternalApi.Velocity.DashboardItem.t()]
        }
  defstruct id: "",
            name: "",
            project_id: "",
            organization_id: "",
            inserted_at: nil,
            updated_at: nil,
            items: []

  field(:id, 1, type: :string)
  field(:name, 2, type: :string)
  field(:project_id, 3, type: :string)
  field(:organization_id, 4, type: :string)
  field(:inserted_at, 5, type: Google.Protobuf.Timestamp)
  field(:updated_at, 6, type: Google.Protobuf.Timestamp)
  field(:items, 7, repeated: true, type: InternalApi.Velocity.DashboardItem)
end

defmodule InternalApi.Velocity.DashboardItem do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          metrics_dashboard_id: String.t(),
          branch_name: String.t(),
          pipeline_file_name: String.t(),
          inserted_at: Google.Protobuf.Timestamp.t(),
          updated_at: Google.Protobuf.Timestamp.t(),
          settings: InternalApi.Velocity.DashboardItemSettings.t(),
          notes: String.t()
        }
  defstruct id: "",
            name: "",
            metrics_dashboard_id: "",
            branch_name: "",
            pipeline_file_name: "",
            inserted_at: nil,
            updated_at: nil,
            settings: nil,
            notes: ""

  field(:id, 1, type: :string)
  field(:name, 2, type: :string)
  field(:metrics_dashboard_id, 3, type: :string)
  field(:branch_name, 4, type: :string)
  field(:pipeline_file_name, 5, type: :string)
  field(:inserted_at, 6, type: Google.Protobuf.Timestamp)
  field(:updated_at, 7, type: Google.Protobuf.Timestamp)
  field(:settings, 8, type: InternalApi.Velocity.DashboardItemSettings)
  field(:notes, 9, type: :string)
end

defmodule InternalApi.Velocity.DashboardItemSettings do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          metric: integer,
          goal: String.t()
        }
  defstruct metric: 0, goal: ""

  field(:metric, 1, type: InternalApi.Velocity.Metric, enum: true)
  field(:goal, 2, type: :string)
end

defmodule InternalApi.Velocity.CreateMetricsDashboardRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          name: String.t(),
          project_id: String.t(),
          organization_id: String.t()
        }
  defstruct name: "", project_id: "", organization_id: ""

  field(:name, 1, type: :string)
  field(:project_id, 2, type: :string)
  field(:organization_id, 3, type: :string)
end

defmodule InternalApi.Velocity.CreateMetricsDashboardResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          dashboard: InternalApi.Velocity.MetricsDashboard.t()
        }
  defstruct dashboard: nil

  field(:dashboard, 1, type: InternalApi.Velocity.MetricsDashboard)
end

defmodule InternalApi.Velocity.UpdateMetricsDashboardRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t()
        }
  defstruct id: "", name: ""

  field(:id, 1, type: :string)
  field(:name, 2, type: :string)
end

defmodule InternalApi.Velocity.UpdateMetricsDashboardResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  defstruct []
end

defmodule InternalApi.Velocity.CreateDashboardItemRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          name: String.t(),
          metrics_dashboard_id: String.t(),
          branch_name: String.t(),
          pipeline_file_name: String.t(),
          settings: InternalApi.Velocity.DashboardItemSettings.t(),
          notes: String.t()
        }
  defstruct name: "",
            metrics_dashboard_id: "",
            branch_name: "",
            pipeline_file_name: "",
            settings: nil,
            notes: ""

  field(:name, 1, type: :string)
  field(:metrics_dashboard_id, 2, type: :string)
  field(:branch_name, 3, type: :string)
  field(:pipeline_file_name, 4, type: :string)
  field(:settings, 5, type: InternalApi.Velocity.DashboardItemSettings)
  field(:notes, 6, type: :string)
end

defmodule InternalApi.Velocity.CreateDashboardItemResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          item: InternalApi.Velocity.DashboardItem.t()
        }
  defstruct item: nil

  field(:item, 1, type: InternalApi.Velocity.DashboardItem)
end

defmodule InternalApi.Velocity.UpdateDashboardItemRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t()
        }
  defstruct id: "", name: ""

  field(:id, 1, type: :string)
  field(:name, 2, type: :string)
end

defmodule InternalApi.Velocity.UpdateDashboardItemResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  defstruct []
end

defmodule InternalApi.Velocity.ChangeDashboardItemNotesRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          id: String.t(),
          notes: String.t()
        }
  defstruct id: "", notes: ""

  field(:id, 1, type: :string)
  field(:notes, 2, type: :string)
end

defmodule InternalApi.Velocity.ChangeDashboardItemNotesResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  defstruct []
end

defmodule InternalApi.Velocity.ListPipelinePerformanceMetricsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          pipeline_file_name: String.t(),
          branch_name: String.t(),
          aggregate: integer,
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t()
        }
  defstruct project_id: "",
            pipeline_file_name: "",
            branch_name: "",
            aggregate: 0,
            from_date: nil,
            to_date: nil

  field(:project_id, 1, type: :string)
  field(:pipeline_file_name, 2, type: :string)
  field(:branch_name, 3, type: :string)
  field(:aggregate, 4, type: InternalApi.Velocity.MetricAggregation, enum: true)
  field(:from_date, 5, type: Google.Protobuf.Timestamp)
  field(:to_date, 6, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.ListPipelinePerformanceMetricsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          all_metrics: [InternalApi.Velocity.PerformanceMetric.t()],
          passed_metrics: [InternalApi.Velocity.PerformanceMetric.t()],
          failed_metrics: [InternalApi.Velocity.PerformanceMetric.t()]
        }
  defstruct all_metrics: [], passed_metrics: [], failed_metrics: []

  field(:all_metrics, 1, repeated: true, type: InternalApi.Velocity.PerformanceMetric)
  field(:passed_metrics, 2, repeated: true, type: InternalApi.Velocity.PerformanceMetric)
  field(:failed_metrics, 3, repeated: true, type: InternalApi.Velocity.PerformanceMetric)
end

defmodule InternalApi.Velocity.PerformanceMetric do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t(),
          count: integer,
          mean_seconds: integer,
          median_seconds: integer,
          min_seconds: integer,
          max_seconds: integer,
          std_dev_seconds: integer,
          p95_seconds: integer
        }
  defstruct from_date: nil,
            to_date: nil,
            count: 0,
            mean_seconds: 0,
            median_seconds: 0,
            min_seconds: 0,
            max_seconds: 0,
            std_dev_seconds: 0,
            p95_seconds: 0

  field(:from_date, 1, type: Google.Protobuf.Timestamp)
  field(:to_date, 2, type: Google.Protobuf.Timestamp)
  field(:count, 3, type: :int32)
  field(:mean_seconds, 4, type: :int32)
  field(:median_seconds, 5, type: :int32)
  field(:min_seconds, 6, type: :int32)
  field(:max_seconds, 7, type: :int32)
  field(:std_dev_seconds, 8, type: :int32)
  field(:p95_seconds, 9, type: :int32)
end

defmodule InternalApi.Velocity.ListPipelineReliabilityMetricsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          pipeline_file_name: String.t(),
          branch_name: String.t(),
          aggregate: integer,
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t()
        }
  defstruct project_id: "",
            pipeline_file_name: "",
            branch_name: "",
            aggregate: 0,
            from_date: nil,
            to_date: nil

  field(:project_id, 1, type: :string)
  field(:pipeline_file_name, 2, type: :string)
  field(:branch_name, 3, type: :string)
  field(:aggregate, 4, type: InternalApi.Velocity.MetricAggregation, enum: true)
  field(:from_date, 5, type: Google.Protobuf.Timestamp)
  field(:to_date, 6, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.ListPipelineReliabilityMetricsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          metrics: [InternalApi.Velocity.ReliabilityMetric.t()]
        }
  defstruct metrics: []

  field(:metrics, 1, repeated: true, type: InternalApi.Velocity.ReliabilityMetric)
end

defmodule InternalApi.Velocity.ReliabilityMetric do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t(),
          all_count: integer,
          passed_count: integer,
          failed_count: integer
        }
  defstruct from_date: nil, to_date: nil, all_count: 0, passed_count: 0, failed_count: 0

  field(:from_date, 1, type: Google.Protobuf.Timestamp)
  field(:to_date, 2, type: Google.Protobuf.Timestamp)
  field(:all_count, 3, type: :int32)
  field(:passed_count, 4, type: :int32)
  field(:failed_count, 5, type: :int32)
end

defmodule InternalApi.Velocity.ListPipelineFrequencyMetricsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          pipeline_file_name: String.t(),
          branch_name: String.t(),
          aggregate: integer,
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t()
        }
  defstruct project_id: "",
            pipeline_file_name: "",
            branch_name: "",
            aggregate: 0,
            from_date: nil,
            to_date: nil

  field(:project_id, 1, type: :string)
  field(:pipeline_file_name, 2, type: :string)
  field(:branch_name, 3, type: :string)
  field(:aggregate, 4, type: InternalApi.Velocity.MetricAggregation, enum: true)
  field(:from_date, 5, type: Google.Protobuf.Timestamp)
  field(:to_date, 6, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.ListPipelineFrequencyMetricsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          metrics: [InternalApi.Velocity.FrequencyMetric.t()]
        }
  defstruct metrics: []

  field(:metrics, 1, repeated: true, type: InternalApi.Velocity.FrequencyMetric)
end

defmodule InternalApi.Velocity.FrequencyMetric do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t(),
          all_count: integer
        }
  defstruct from_date: nil, to_date: nil, all_count: 0

  field(:from_date, 1, type: Google.Protobuf.Timestamp)
  field(:to_date, 2, type: Google.Protobuf.Timestamp)
  field(:all_count, 3, type: :int32)
end

defmodule InternalApi.Velocity.DescribeProjectPerformanceRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          pipeline_file_name: String.t(),
          branch_name: String.t(),
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t()
        }
  defstruct project_id: "", pipeline_file_name: "", branch_name: "", from_date: nil, to_date: nil

  field(:project_id, 1, type: :string)
  field(:pipeline_file_name, 2, type: :string)
  field(:branch_name, 3, type: :string)
  field(:from_date, 4, type: Google.Protobuf.Timestamp)
  field(:to_date, 5, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.DescribeProjectPerformanceResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          mean_time_to_recovery_seconds: integer,
          last_successful_run_at: Google.Protobuf.Timestamp.t(),
          from_date: Google.Protobuf.Timestamp.t(),
          to_date: Google.Protobuf.Timestamp.t()
        }
  defstruct mean_time_to_recovery_seconds: 0,
            last_successful_run_at: nil,
            from_date: nil,
            to_date: nil

  field(:mean_time_to_recovery_seconds, 1, type: :int32)
  field(:last_successful_run_at, 2, type: Google.Protobuf.Timestamp)
  field(:from_date, 3, type: Google.Protobuf.Timestamp)
  field(:to_date, 4, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.DescribeProjectSettingsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t()
        }
  defstruct project_id: ""

  field(:project_id, 1, type: :string)
end

defmodule InternalApi.Velocity.DescribeProjectSettingsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          settings: InternalApi.Velocity.Settings.t()
        }
  defstruct settings: nil

  field(:settings, 1, type: InternalApi.Velocity.Settings)
end

defmodule InternalApi.Velocity.UpdateProjectSettingsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          settings: InternalApi.Velocity.Settings.t()
        }
  defstruct project_id: "", settings: nil

  field(:project_id, 1, type: :string)
  field(:settings, 2, type: InternalApi.Velocity.Settings)
end

defmodule InternalApi.Velocity.UpdateProjectSettingsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          settings: InternalApi.Velocity.Settings.t()
        }
  defstruct settings: nil

  field(:settings, 1, type: InternalApi.Velocity.Settings)
end

defmodule InternalApi.Velocity.Settings do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          cd_branch_name: String.t(),
          cd_pipeline_file_name: String.t(),
          ci_branch_name: String.t(),
          ci_pipeline_file_name: String.t()
        }
  defstruct cd_branch_name: "",
            cd_pipeline_file_name: "",
            ci_branch_name: "",
            ci_pipeline_file_name: ""

  field(:cd_branch_name, 1, type: :string)
  field(:cd_pipeline_file_name, 2, type: :string)
  field(:ci_branch_name, 3, type: :string)
  field(:ci_pipeline_file_name, 4, type: :string)
end

defmodule InternalApi.Velocity.ListPipelineSummariesRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          pipeline_ids: [String.t()]
        }
  defstruct pipeline_ids: []

  field(:pipeline_ids, 1, repeated: true, type: :string)
end

defmodule InternalApi.Velocity.ListPipelineSummariesResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          pipeline_summaries: [InternalApi.Velocity.PipelineSummary.t()]
        }
  defstruct pipeline_summaries: []

  field(:pipeline_summaries, 1, repeated: true, type: InternalApi.Velocity.PipelineSummary)
end

defmodule InternalApi.Velocity.ListJobSummariesRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          job_ids: [String.t()]
        }
  defstruct job_ids: []

  field(:job_ids, 1, repeated: true, type: :string)
end

defmodule InternalApi.Velocity.ListJobSummariesResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          job_summaries: [InternalApi.Velocity.JobSummary.t()]
        }
  defstruct job_summaries: []

  field(:job_summaries, 1, repeated: true, type: InternalApi.Velocity.JobSummary)
end

defmodule InternalApi.Velocity.PipelineSummary do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          pipeline_id: String.t(),
          summary: InternalApi.Velocity.Summary.t()
        }
  defstruct pipeline_id: "", summary: nil

  field(:pipeline_id, 1, type: :string)
  field(:summary, 3, type: InternalApi.Velocity.Summary)
end

defmodule InternalApi.Velocity.JobSummary do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          job_id: String.t(),
          pipeline_id: String.t(),
          summary: InternalApi.Velocity.Summary.t()
        }
  defstruct job_id: "", pipeline_id: "", summary: nil

  field(:job_id, 1, type: :string)
  field(:pipeline_id, 2, type: :string)
  field(:summary, 4, type: InternalApi.Velocity.Summary)
end

defmodule InternalApi.Velocity.Summary do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          total: integer,
          passed: integer,
          skipped: integer,
          error: integer,
          failed: integer,
          disabled: integer,
          duration: integer
        }
  defstruct total: 0, passed: 0, skipped: 0, error: 0, failed: 0, disabled: 0, duration: 0

  field(:total, 1, type: :int32)
  field(:passed, 2, type: :int32)
  field(:skipped, 3, type: :int32)
  field(:error, 4, type: :int32)
  field(:failed, 5, type: :int32)
  field(:disabled, 6, type: :int32)
  field(:duration, 7, type: :int64)
end

defmodule InternalApi.Velocity.PipelineSummaryAvailableEvent do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          pipeline_id: String.t(),
          timestamp: Google.Protobuf.Timestamp.t()
        }
  defstruct pipeline_id: "", timestamp: nil

  field(:pipeline_id, 1, type: :string)
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.JobSummaryAvailableEvent do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          job_id: String.t(),
          timestamp: Google.Protobuf.Timestamp.t()
        }
  defstruct job_id: "", timestamp: nil

  field(:job_id, 1, type: :string)
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Velocity.CollectPipelineMetricsEvent do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          project_id: String.t(),
          organization_id: String.t(),
          pipeline_file_name: String.t(),
          branch_name: String.t(),
          metric_day: Google.Protobuf.Timestamp.t(),
          timestamp: Google.Protobuf.Timestamp.t(),
          project_name: String.t()
        }
  defstruct project_id: "",
            organization_id: "",
            pipeline_file_name: "",
            branch_name: "",
            metric_day: nil,
            timestamp: nil,
            project_name: ""

  field(:project_id, 1, type: :string)
  field(:organization_id, 2, type: :string)
  field(:pipeline_file_name, 3, type: :string)
  field(:branch_name, 4, type: :string)
  field(:metric_day, 5, type: Google.Protobuf.Timestamp)
  field(:timestamp, 6, type: Google.Protobuf.Timestamp)
  field(:project_name, 7, type: :string)
end

defmodule InternalApi.Velocity.CollectSuperjerryJobReportEvent do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          organization_id: String.t(),
          project_id: String.t(),
          pipeline_id: String.t(),
          job_id: String.t()
        }
  defstruct organization_id: "", project_id: "", pipeline_id: "", job_id: ""

  field(:organization_id, 1, type: :string)
  field(:project_id, 2, type: :string)
  field(:pipeline_id, 3, type: :string)
  field(:job_id, 4, type: :string)
end

defmodule InternalApi.Velocity.Metric do
  @moduledoc false
  use Protobuf, enum: true, syntax: :proto3

  field(:METRIC_UNSPECIFIED, 0)
  field(:METRIC_PERFORMANCE, 1)
  field(:METRIC_FREQUENCY, 2)
  field(:METRIC_RELIABILITY, 3)
end

defmodule InternalApi.Velocity.MetricAggregation do
  @moduledoc false
  use Protobuf, enum: true, syntax: :proto3

  field(:RANGE, 0)
  field(:DAILY, 1)
end

defmodule InternalApi.Velocity.PipelineMetricsService.Service do
  @moduledoc false
  use GRPC.Service, name: "InternalApi.Velocity.PipelineMetricsService"

  rpc(
    :ListPipelineSummaries,
    InternalApi.Velocity.ListPipelineSummariesRequest,
    InternalApi.Velocity.ListPipelineSummariesResponse
  )

  rpc(
    :ListJobSummaries,
    InternalApi.Velocity.ListJobSummariesRequest,
    InternalApi.Velocity.ListJobSummariesResponse
  )

  rpc(
    :ListPipelinePerformanceMetrics,
    InternalApi.Velocity.ListPipelinePerformanceMetricsRequest,
    InternalApi.Velocity.ListPipelinePerformanceMetricsResponse
  )

  rpc(
    :ListPipelineReliabilityMetrics,
    InternalApi.Velocity.ListPipelineReliabilityMetricsRequest,
    InternalApi.Velocity.ListPipelineReliabilityMetricsResponse
  )

  rpc(
    :ListPipelineFrequencyMetrics,
    InternalApi.Velocity.ListPipelineFrequencyMetricsRequest,
    InternalApi.Velocity.ListPipelineFrequencyMetricsResponse
  )

  rpc(
    :DescribeProjectPerformance,
    InternalApi.Velocity.DescribeProjectPerformanceRequest,
    InternalApi.Velocity.DescribeProjectPerformanceResponse
  )

  rpc(
    :DescribeProjectSettings,
    InternalApi.Velocity.DescribeProjectSettingsRequest,
    InternalApi.Velocity.DescribeProjectSettingsResponse
  )

  rpc(
    :UpdateProjectSettings,
    InternalApi.Velocity.UpdateProjectSettingsRequest,
    InternalApi.Velocity.UpdateProjectSettingsResponse
  )

  rpc(
    :DescribeMetricsDashboard,
    InternalApi.Velocity.DescribeMetricsDashboardRequest,
    InternalApi.Velocity.DescribeMetricsDashboardResponse
  )

  rpc(
    :ListMetricsDashboards,
    InternalApi.Velocity.ListMetricsDashboardsRequest,
    InternalApi.Velocity.ListMetricsDashboardsResponse
  )

  rpc(
    :CreateMetricsDashboard,
    InternalApi.Velocity.CreateMetricsDashboardRequest,
    InternalApi.Velocity.CreateMetricsDashboardResponse
  )

  rpc(
    :UpdateMetricsDashboard,
    InternalApi.Velocity.UpdateMetricsDashboardRequest,
    InternalApi.Velocity.UpdateMetricsDashboardResponse
  )

  rpc(
    :DeleteMetricsDashboard,
    InternalApi.Velocity.DeleteMetricsDashboardRequest,
    InternalApi.Velocity.DeleteMetricsDashboardResponse
  )

  rpc(
    :CreateDashboardItem,
    InternalApi.Velocity.CreateDashboardItemRequest,
    InternalApi.Velocity.CreateDashboardItemResponse
  )

  rpc(
    :UpdateDashboardItem,
    InternalApi.Velocity.UpdateDashboardItemRequest,
    InternalApi.Velocity.UpdateDashboardItemResponse
  )

  rpc(
    :DeleteDashboardItem,
    InternalApi.Velocity.DeleteDashboardItemRequest,
    InternalApi.Velocity.DeleteDashboardItemResponse
  )

  rpc(
    :DescribeDashboardItem,
    InternalApi.Velocity.DescribeDashboardItemRequest,
    InternalApi.Velocity.DescribeDashboardItemResponse
  )

  rpc(
    :ChangeDashboardItemNotes,
    InternalApi.Velocity.ChangeDashboardItemNotesRequest,
    InternalApi.Velocity.ChangeDashboardItemNotesResponse
  )

  rpc(
    :FetchOrganizationHealth,
    InternalApi.Velocity.OrganizationHealthRequest,
    InternalApi.Velocity.OrganizationHealthResponse
  )

  rpc(
    :ListFlakyTestsFilters,
    InternalApi.Velocity.ListFlakyTestsFiltersRequest,
    InternalApi.Velocity.ListFlakyTestsFiltersResponse
  )

  rpc(
    :CreateFlakyTestsFilter,
    InternalApi.Velocity.CreateFlakyTestsFilterRequest,
    InternalApi.Velocity.CreateFlakyTestsFilterResponse
  )

  rpc(
    :RemoveFlakyTestsFilter,
    InternalApi.Velocity.RemoveFlakyTestsFilterRequest,
    InternalApi.Velocity.RemoveFlakyTestsFilterResponse
  )

  rpc(
    :UpdateFlakyTestsFilter,
    InternalApi.Velocity.UpdateFlakyTestsFilterRequest,
    InternalApi.Velocity.UpdateFlakyTestsFilterResponse
  )

  rpc(
    :InitializeFlakyTestsFilters,
    InternalApi.Velocity.InitializeFlakyTestsFiltersRequest,
    InternalApi.Velocity.InitializeFlakyTestsFiltersResponse
  )
end

defmodule InternalApi.Velocity.PipelineMetricsService.Stub do
  @moduledoc false
  use GRPC.Stub, service: InternalApi.Velocity.PipelineMetricsService.Service
end
