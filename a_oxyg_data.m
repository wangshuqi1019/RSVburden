clc; clear;

% =========================================================================
% Oxygen Therapy Data Processing, Validation, and Segmented Export Pipeline
% =========================================================================

disp('1. Loading raw oxygen therapy data...');
file_path = 'data_original/analysis_result_2026-04-10_oxygen.xlsx'; 
sheet_name = 'analysis_result_2026-04-10_oxyg'; 

opts = detectImportOptions(file_path, 'Sheet', sheet_name);
opts = setvartype(opts, 'string'); 
df = readtable(file_path, opts);

% -------------------------------------------------------------------------
disp('2. Building Global Unique IDs...');
[hospitals, ~, hosp_idx] = unique(df.hospital_name, 'stable');
df.hospital_id = hosp_idx;
df.Global_ID = string(df.hospital_id) + "_" + string(df.patient_code);

% -------------------------------------------------------------------------
disp('3. Cleaning demographics and removing invalid records...');

% Sex Standardization (Defensive check for column existence)
if ismember('sex', df.Properties.VariableNames)
    raw_sex = strtrim(upper(string(df.sex))); 
    clean_sex = repmat("", height(df), 1);    
    clean_sex(ismember(raw_sex, ["男", "1", "M", "男性"])) = "男";
    clean_sex(ismember(raw_sex, ["女", "2", "F", "女性"])) = "女";
    df.Clean_Sex = clean_sex;
end

% Age Cleaning and Month Calculation
if ismember('age', df.Properties.VariableNames)
    raw_age = strtrim(string(df.age));
    age_months = NaN(height(df), 1); 
    
    for i = 1:height(df)
        val = raw_age(i);
        if ismissing(val) || val == "", continue; end
        
        % Regex patterns for various Chinese age formats
        tok = regexp(val, '^(\d+)\s*岁\s*(\d+)\s*月', 'tokens');
        if ~isempty(tok), age_months(i) = str2double(tok{1}{1}) * 12 + str2double(tok{1}{2}); continue; end
        tok = regexp(val, '^(\d+)\s*岁', 'tokens');
        if ~isempty(tok), age_months(i) = str2double(tok{1}{1}) * 12; continue; end
        tok = regexp(val, '^(\d+)\s*月\s*(\d+)\s*天', 'tokens');
        if ~isempty(tok), age_months(i) = str2double(tok{1}{1}); continue; end
        tok = regexp(val, '^(\d+)\s*月', 'tokens');
        if ~isempty(tok), age_months(i) = str2double(tok{1}{1}); continue; end
        tok = regexp(val, '\d+\s*天', 'match');
        if ~isempty(tok), age_months(i) = 0; continue; end
        
        num_val = str2double(val);
        if ~isnan(num_val) && num_val >= 0 && num_val <= 120 
            age_months(i) = num_val * 12;
        end
    end
    
    df.Clean_Age_Years = floor(age_months / 12);
    df.Age_Group = repmat("缺失或异常", height(df), 1);
    df.Age_Group(age_months <= 60) = "<5岁";
    df.Age_Group(age_months > 60 & age_months < 780) = "5-64岁";
    df.Age_Group(age_months >= 780) = "≥65岁";
    
    % Remove records with missing or abnormal age data
    disp(' -> Removing records with missing or abnormal age...');
    valid_age_idx = df.Age_Group ~= "缺失或异常";
    df = df(valid_age_idx, :);
    fprintf(' -> Done. Remaining oxygen records with valid age: %d.\n', height(df));
end

% -------------------------------------------------------------------------
disp('4. Parsing dates and calculating duration (0-day records set to 0.5)...');

try
    df.Clean_Start_Date    = datetime(df.new_start_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_End_Date      = datetime(df.new_end_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_Combined_Date = datetime(df.new_date, 'InputFormat', 'yyyy-MM-dd');
catch
    df.Clean_Start_Date    = datetime(df.new_start_date);
    df.Clean_End_Date      = datetime(df.new_end_date);
    df.Clean_Combined_Date = datetime(df.new_date);
end

% Calculate oxygen therapy duration
df.Oxygen_Days = days(df.Clean_End_Date - df.Clean_Start_Date);

% Core adjustment: Same-day start/end records are counted as 0.5 days
df.Oxygen_Days(df.Oxygen_Days == 0) = 0.5;

% Logic cleaning: Set negative durations to NaN
invalid_oxy_idx = df.Oxygen_Days < 0;
df.Oxygen_Days(invalid_oxy_idx) = NaN;

% -------------------------------------------------------------------------
disp('5. Applying strict timeframe filter (2023.09.01 - 2025.08.31)...');

global_start = datetime('2023-09-01', 'InputFormat', 'yyyy-MM-dd');
global_end   = datetime('2025-08-31', 'InputFormat', 'yyyy-MM-dd');

valid_idx = df.Clean_Combined_Date >= global_start & df.Clean_Combined_Date <= global_end;
df = df(valid_idx, :);

fprintf(' -> Time filter applied. Remaining valid oxygen records: %d.\n', height(df));

% -------------------------------------------------------------------------
disp('6. Statistical grouping and file export...');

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
    
    % Slicing data for the current time period
    curr_idx = df.Clean_Combined_Date >= p_start & df.Clean_Combined_Date <= p_end;
    curr_df = df(curr_idx, :);
    valid_counts(p) = height(curr_df);
    
    if isempty(curr_df)
        fprintf('  ! Warning: No data in this period, skipping export.\n');
        continue;
    end
    
    % Initialize Summary table
    num_rows = length(hospitals);
    Results = table('Size', [num_rows, 9], ...
        'VariableTypes', {'double', 'string', 'double', 'double', 'double', 'double', ...
                          'datetime', 'datetime', 'double'}, ...
        'VariableNames', {'Hospital_ID', 'Hospital_Name', 'Oxygen_Entries_Count', 'Distinct_Patients', ...
                          'Median_Oxygen_Days', 'Oxygen_Valid_Sample', 'First_Oxygen_Date', 'Last_Oxygen_Date', 'Reporting_Duration_Days'});
    
    Results.Median_Oxygen_Days(:) = NaN;
    Results.Oxygen_Valid_Sample(:)  = NaN;
    
    row_idx = 1;
    for i = 1:length(hospitals)
        sub_data = curr_df(curr_df.hospital_id == i, :);
        
        Results.Hospital_ID(row_idx)   = i;
        Results.Hospital_Name(row_idx) = hospitals(i);
        
        if isempty(sub_data)
            row_idx = row_idx + 1; continue; 
        end
        
        % Basic count and distinct patient statistics
        Results.Oxygen_Entries_Count(row_idx) = height(sub_data);
        Results.Distinct_Patients(row_idx)    = length(unique(sub_data.Global_ID));
        
        % Date range and duration tracking
        Results.First_Oxygen_Date(row_idx) = min(sub_data.Clean_Combined_Date, [], 'omitnan');
        Results.Last_Oxygen_Date(row_idx)  = max(sub_data.Clean_Combined_Date, [], 'omitnan');
        Results.Reporting_Duration_Days(row_idx) = days(Results.Last_Oxygen_Date(row_idx) - Results.First_Oxygen_Date(row_idx));
        
        % Median duration and sample size tracking
        Results.Median_Oxygen_Days(row_idx)  = median(sub_data.Oxygen_Days, 'omitnan'); 
        Results.Oxygen_Valid_Sample(row_idx) = sum(~isnan(sub_data.Oxygen_Days));
        
        row_idx = row_idx + 1;
    end
    
    % --- 6.3 Formatting detailed CSV output ---
    export_df = curr_df;
    csv_clean_date = @(d) fillmissing(string(d, 'yyyy-MM-dd'), 'constant', "");
    csv_clean_num  = @(n) strrep(string(n), "NaN", "");
    
    export_df.Clean_Start_Date    = csv_clean_date(export_df.Clean_Start_Date);
    export_df.Clean_End_Date      = csv_clean_date(export_df.Clean_End_Date);
    export_df.Clean_Combined_Date = csv_clean_date(export_df.Clean_Combined_Date);
    export_df.Oxygen_Days         = csv_clean_num(export_df.Oxygen_Days);
    
    % Re-map cleaned age/sex for export if they exist
    if ismember('Clean_Age_Years', export_df.Properties.VariableNames)
        export_df.age = csv_clean_num(export_df.Clean_Age_Years);
    end
    if ismember('Clean_Sex', export_df.Properties.VariableNames)
        export_df.sex = export_df.Clean_Sex;
    end
    
    % Remove internal processing columns for clean output
    cols_to_remove = {'batch', 'start_date', 'end_date', ...
                      'process_start_date', 'process_end_date', ...
                      'new_start_date', 'new_end_date', ...
                      'process_date', 'new_date', ...
                      'Clean_Age_Years', 'Clean_Sex', 'Age_Group'};
    actual_remove = intersect(export_df.Properties.VariableNames, cols_to_remove);
    export_df = removevars(export_df, actual_remove);
    
    % --- 6.4 Formatting Summary Excel output ---
    export_Results = Results;
    sum_clean_date = @(d) fillmissing(string(d, 'yyyy-MM-dd'), 'constant', "NA");
    export_Results.First_Oxygen_Date = sum_clean_date(export_Results.First_Oxygen_Date);
    export_Results.Last_Oxygen_Date  = sum_clean_date(export_Results.Last_Oxygen_Date);
    
    % Convert to cell to show "NA" for missing values
    med_oxy_cell  = num2cell(export_Results.Median_Oxygen_Days);
    samp_oxy_cell = num2cell(export_Results.Oxygen_Valid_Sample);
    
    med_oxy_cell(isnan(export_Results.Median_Oxygen_Days))   = {'NA'};
    samp_oxy_cell(isnan(export_Results.Oxygen_Valid_Sample)) = {'NA'};
    
    export_Results.Median_Oxygen_Days  = med_oxy_cell;
    export_Results.Oxygen_Valid_Sample = samp_oxy_cell;
    
    dur_cell = num2cell(export_Results.Reporting_Duration_Days);
    dur_cell(isnan(export_Results.Reporting_Duration_Days)) = {'NA'};
    export_Results.Reporting_Duration_Days = dur_cell;
    
    % --- 6.5 File Writing ---
    csv_filename = sprintf('data_processed/a_oxygen_data_%s.csv', p_name);
    excel_filename = sprintf('data/a_oxygen_summary_%s.xlsx', p_name);
    
    writetable(export_df, csv_filename);
    writetable(export_Results, excel_filename);
    
    fprintf('  => Successfully saved: %s\n', csv_filename);
    fprintf('  => Successfully saved: %s\n', excel_filename);
end

% =========================================================================
% Final record count summary
disp('=========================================================================');
disp('Processing complete! Summary of valid oxygen therapy entries:');
for p = 1:length(periods)
    fprintf('  [%s] Remaining valid records (Age & Time filtered): %d\n', periods(p).name, valid_counts(p));
end
disp('=========================================================================');
