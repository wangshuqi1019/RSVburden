clc; clear;
rng(10000); % Maintain consistency for reproducibility

% =========================================================================
% RSV Clinical Severity Estimation: Gamma Distribution Fitting
%
% Goal: Estimate the shape (alpha) and scale (beta) parameters of Gamma 
% distributions for Hospital Length of Stay (LOS) and Oxygen Therapy 
% Duration for pediatric and elderly populations.
% =========================================================================

%% ===================== 1. Global Configuration =====================
target_period = 'overall_23to25';
t_start = datetime('2023-09-01');
t_end   = datetime('2025-08-31');

fprintf('======================================================\n');
fprintf('>>> Starting Gamma Parameter Estimation Pipeline <<<\n');
fprintf('Period: %s (%s to %s)\n', target_period, datestr(t_start, 'yyyy.mm.dd'), datestr(t_end, 'yyyy.mm.dd'));
fprintf('======================================================\n\n');

%% ===================== 2. Data Loading & Pre-processing =====================

% --- 2.1 Load Summary and Whitelist ---
file_summary = sprintf('data/c_data_input_%s.xlsx', target_period);
if ~isfile(file_summary)
    error('Execution failed: Summary file %s not found.', file_summary);
end
df_summ = readtable(file_summary, 'VariableNamingRule', 'preserve');
valid_hosp_names = string(unique(df_summ.Hospital_Name)); 

% --- 2.2 Load Raw Clinical Micro-data ---
file_inpatient = sprintf('data_processed/a_inpatient_data_%s.csv', target_period);
file_oxygen    = sprintf('data_processed/a_oxygen_data_%s.csv', target_period);

if ~isfile(file_inpatient) || ~isfile(file_oxygen)
    error('Execution failed: Missing raw inpatient or oxygen CSV files for period %s.', target_period);
end

df_inp = safe_read_csv(file_inpatient);
df_oxy = safe_read_csv(file_oxygen);

% --- 2.3 Filtering & Demographic Alignment ---
disp('Cleaning micro-data and aligning age groups...');
df_inp = filter_micro_data(df_inp, valid_hosp_names, t_start, t_end);
df_oxy = filter_micro_data(df_oxy, valid_hosp_names, t_start, t_end);

if ~isempty(df_inp) && ismember('age', df_inp.Properties.VariableNames)
    df_inp.NumAge = str2double(string(df_inp.age));
    df_inp.True_UID = string(df_inp.hospital_name) + "_" + string(df_inp.patient_code);
else
    error('Demographic data (age/patient_code) missing from inpatient file.');
end

% Map age from inpatient table to oxygen table for consistency
if ~isempty(df_oxy) && ismember('patient_code', df_oxy.Properties.VariableNames)
    df_oxy.True_UID = string(df_oxy.hospital_name) + "_" + string(df_oxy.patient_code);
    [uniq_ip_uid, u_idx] = unique(df_inp.True_UID, 'stable');
    age_dict = dictionary(uniq_ip_uid, df_inp.NumAge(u_idx));
    
    valid_mask = isKey(age_dict, df_oxy.True_UID);
    df_oxy = df_oxy(valid_mask, :);
    df_oxy.NumAge = age_dict(df_oxy.True_UID);
else
    error('Patient linkage keys missing from oxygen file.');
end

%% ===================== 3. Core Statistical Estimation =====================

% Extract valid numerical values for fitting
data_groups = struct();
data_groups(1).label = 'Pediatric (<5Y) - Hospital LOS';
data_groups(1).vals  = get_valid_nums(df_inp(df_inp.NumAge < 5, :), 'LOS_Days');

data_groups(2).label = 'Elderly (>=65Y) - Hospital LOS';
data_groups(2).vals  = get_valid_nums(df_inp(df_inp.NumAge >= 65, :), 'LOS_Days');

data_groups(3).label = 'Pediatric (<5Y) - Oxygen Duration';
data_groups(3).vals  = get_valid_nums(df_oxy(df_oxy.NumAge < 5, :), 'Oxygen_Days');

data_groups(4).label = 'Elderly (>=65Y) - Oxygen Duration';
data_groups(4).vals  = get_valid_nums(df_oxy(df_oxy.NumAge >= 65, :), 'Oxygen_Days');

fprintf('\n------------------------------------------------------\n');
fprintf('GAMMA DISTRIBUTION FIT RESULTS (MLE)\n');
fprintf('------------------------------------------------------\n');

for i = 1:length(data_groups)
    current = data_groups(i);
    vals = current.vals;
    n = length(vals);
    
    fprintf('Subgroup: %s\n', current.label);
    
    if n < 5
        fprintf('  ! Status: Insufficient data for reliable fitting (n = %d)\n\n', n);
        continue;
    end
    
    try
        % Perform Gamma Fit (MLE)
        phat = gamfit(vals);
        alpha = phat(1);
        beta  = phat(2);
        obs_median = median(vals);
        
        % Calculate Theoretical Median for comparison
        theo_median = gaminv(0.5, alpha, beta);
        
        fprintf('  - Sample Size (n)   : %s\n', fmt_n(n));
        fprintf('  - Observed Median   : %.2f days\n', obs_median);
        fprintf('  - Shape Parameter (alpha): %.4f\n', alpha);
        fprintf('  - Scale Parameter (beta) : %.4f\n', beta);
        fprintf('  - Theoretical Median: %.2f days\n\n', theo_median);
    catch
        fprintf('  ! Status: Fitting algorithm failed to converge for this subgroup.\n\n');
    end
end

disp('======================================================');
disp('✨ Analysis Complete! All parameters exported to console.');
disp('======================================================');

%% ===================== Helper Functions =====================

function s = fmt_n(num)
    % Formats integers with comma separators
    s = num2str(round(num));
    len = length(s);
    for i = len-3:-3:1
        s = [s(1:i), ',', s(i+1:end)];
    end
end

function vals = get_valid_nums(df, col_name)
    % Extracts valid, positive numeric data for distribution fitting
    if isempty(df) || ~ismember(col_name, df.Properties.VariableNames)
        vals = []; return;
    end
    num_vals = str2double(string(df.(col_name)));
    vals = num_vals(~isnan(num_vals) & ~isinf(num_vals) & (num_vals > 0));
end

function df = safe_read_csv(filename)
    % Reads CSV with all columns as strings to prevent precision folding
    opts = detectImportOptions(filename, 'VariableNamingRule', 'preserve');
    all_vars = opts.VariableNames;
    opts = setvartype(opts, all_vars, 'string');
    df = readtable(filename, opts);
end

function df = filter_micro_data(df, valid_hosp_names, t_start, t_end)
    % Standardizes hospital filtering and time-window clipping
    if isempty(df), return; end
    if ismember('Hospital_Name', df.Properties.VariableNames)
        h_col = 'Hospital_Name';
    else
        h_col = 'hospital_name';
    end
    df = df(ismember(string(df.(h_col)), valid_hosp_names), :);
    
    d_col = '';
    pos_cols = {'Discharge_Date', 'Admission_Date', 'Visit_Date', 'date', 'Clean_Combined_Date'};
    for i = 1:length(pos_cols)
        if ismember(pos_cols{i}, df.Properties.VariableNames), d_col = pos_cols{i}; break; end
    end
    
    if ~isempty(d_col)
        if ~isdatetime(df.(d_col))
            str_dates = string(df.(d_col));
            str_dates(str_dates == "NA" | ismissing(str_dates)) = "";
            df.(d_col) = datetime(str_dates, 'InputFormat', 'yyyy-MM-dd'); 
        end
        df = df(df.(d_col) >= t_start & df.(d_col) <= t_end & ~isnat(df.(d_col)), :);
    end
end