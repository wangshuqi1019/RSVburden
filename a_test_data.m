clc; clear;

% =========================================================================
% Lab Test Data Processing, Validation, and Segmented Export Pipeline
% =========================================================================

disp('1. Loading raw laboratory test data...');
% Update file path as needed
file_path = 'data_original/analysis_result_2026-04-10_test.xlsx'; 
sheet_name = 'analysis_result_2026-04-10_test'; 

opts = detectImportOptions(file_path, 'Sheet', sheet_name);
opts = setvartype(opts, 'string'); 
df = readtable(file_path, opts);

% -------------------------------------------------------------------------
disp('2. Generating unique Global IDs...');
[hospitals, ~, hosp_idx] = unique(df.hospital_name, 'stable');
df.hospital_id = hosp_idx;
df.Global_ID = string(df.hospital_id) + "_" + string(df.patient_code);

% -------------------------------------------------------------------------
disp('3. Parsing laboratory test dates...');

% Date parsing with defensive handling for various input formats
try
    df.Clean_Test_Date     = datetime(df.new_test_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_Combined_Date = datetime(df.new_date, 'InputFormat', 'yyyy-MM-dd');
catch
    df.Clean_Test_Date     = datetime(df.new_test_date);
    df.Clean_Combined_Date = datetime(df.new_date);
end

% -------------------------------------------------------------------------
disp('4. Filtering by strict timeframe (2023.09.01 - 2025.08.31)...');

% Exclude records outside the defined research window using Clean_Combined_Date
global_start = datetime('2023-09-01', 'InputFormat', 'yyyy-MM-dd');
global_end   = datetime('2025-08-31', 'InputFormat', 'yyyy-MM-dd');

valid_idx = df.Clean_Combined_Date >= global_start & df.Clean_Combined_Date <= global_end;
df = df(valid_idx, :);

fprintf(' -> Out-of-bound records removed. Remaining valid test records: %d\n', height(df));

% -------------------------------------------------------------------------
disp('5. Calculating summaries and exporting results by time period...');

% Define standard export periods
periods = struct();
periods(1).name = 'overall_23to25';
periods(1).start_date = datetime('2023-09-01');
periods(1).end_date   = datetime('2025-08-31');

periods(2).name = '2023_2024';
periods(2).start_date = datetime('2023-09-01');
periods(2).end_date   = datetime('2024-08-31');

periods(3).name = '2024_2025';
periods(3).start_date = datetime('2024-09-01');
periods(3).end_date   = datetime('2025-08-31');

valid_counts = zeros(length(periods), 1);

for p = 1:length(periods)
    p_name  = periods(p).name;
    p_start = periods(p).start_date;
    p_end   = periods(p).end_date;
    
    fprintf('\n>>> Processing period: %s (%s to %s)\n', p_name, datestr(p_start,'yyyy-mm-dd'), datestr(p_end,'yyyy-mm-dd'));
    
    % Slicing data for the current period
    curr_idx = df.Clean_Combined_Date >= p_start & df.Clean_Combined_Date <= p_end;
    curr_df = df(curr_idx, :);
    valid_counts(p) = height(curr_df);
    
    if isempty(curr_df)
        fprintf('  ! Warning: No data found for this period. Skipping export.\n');
        continue;
    end

    % --- 5.2 Summary Statistics ---
    % Statistics are calculated at the Hospital level
    num_rows = length(hospitals);
    Results = table('Size', [num_rows, 7], ...
        'VariableTypes', {'double', 'string', 'double', 'double', ...
                          'datetime', 'datetime', 'double'}, ...
        'VariableNames', {'Hospital_ID', 'Hospital_Name', 'Test_Entries_Count', 'Distinct_Patients_Tested', ...
                          'First_Test_Date', 'Last_Test_Date', 'Reporting_Duration_Days'});

    row_idx = 1;
    for i = 1:length(hospitals)
        sub_data = curr_df(curr_df.hospital_id == i, :);
        
        Results.Hospital_ID(row_idx)   = i;
        Results.Hospital_Name(row_idx) = hospitals(i);
        
        if isempty(sub_data)
            row_idx = row_idx + 1; continue; 
        end
        
        % Core volume and coverage metrics
        Results.Test_Entries_Count(row_idx)       = height(sub_data);
        Results.Distinct_Patients_Tested(row_idx) = length(unique(sub_data.Global_ID));
        
        % Timeframe window for lab reporting
        Results.First_Test_Date(row_idx) = min(sub_data.Clean_Combined_Date, [], 'omitnan');
        Results.Last_Test_Date(row_idx)  = max(sub_data.Clean_Combined_Date, [], 'omitnan');
        
        % Calculate total duration of the reporting period
        Results.Reporting_Duration_Days(row_idx) = days(Results.Last_Test_Date(row_idx) - Results.First_Test_Date(row_idx));
        
        row_idx = row_idx + 1;
    end

    % --- 5.3 Formatting detailed CSV output ---
    export_df = curr_df;

    csv_clean_date = @(d) fillmissing(string(d, 'yyyy-MM-dd'), 'constant', "");

    export_df.Clean_Test_Date     = csv_clean_date(export_df.Clean_Test_Date);
    export_df.Clean_Combined_Date = csv_clean_date(export_df.Clean_Combined_Date);

    % Remove internal processing columns for clean publication
    cols_to_remove = {'batch', 'test_date', 'process_test_date', ...
                      'new_test_date', 'process_date', 'new_date'};
    actual_remove = intersect(export_df.Properties.VariableNames, cols_to_remove);
    export_df = removevars(export_df, actual_remove);

    % --- 5.4 Formatting Summary Excel output ---
    export_Results = Results;

    sum_clean_date = @(d) fillmissing(string(d, 'yyyy-MM-dd'), 'constant', "NA");
    export_Results.First_Test_Date = sum_clean_date(export_Results.First_Test_Date);
    export_Results.Last_Test_Date  = sum_clean_date(export_Results.Last_Test_Date);

    dur_cell = num2cell(export_Results.Reporting_Duration_Days);
    dur_cell(isnan(export_Results.Reporting_Duration_Days)) = {'NA'};
    export_Results.Reporting_Duration_Days = dur_cell;

    % --- 5.5 File Export ---
    csv_filename = sprintf('data_processed/a_test_data_%s.csv', p_name);
    excel_filename = sprintf('data/a_test_summary_%s.xlsx', p_name);

    writetable(export_df, csv_filename);
    writetable(export_Results, excel_filename);
    
    fprintf('  => Successfully saved: %s\n', csv_filename);
    fprintf('  => Successfully saved: %s\n', excel_filename);
end

% =========================================================================
% Final valid record count overview
disp('=========================================================================');
disp('Processing complete! Summary of valid test entries:');
for p = 1:length(periods)
    fprintf('  [%s] Remaining valid test records (Time filtered): %d\n', periods(p).name, valid_counts(p));
end
disp('=========================================================================');
