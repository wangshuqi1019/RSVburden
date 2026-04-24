clc; clear;
rng(10000);

% =========================================================================
% Multi-Dimensional Data Aggregation Engine (Step 0)
%
% Goal: Strictly align headers across four major clinical datasets and 
% perform cross-table deduplication using Hospital Names and Patient Codes.
% =========================================================================

fprintf('>>> Initializing [Step 0] Clinical Data Aggregation Engine <<<\n');

%% ===================== 1. Parameter Configuration =====================
periods = {'overall_23to25', '2023_2024', '2024_2025'}; 
age_groups = ["全年龄段(总计)", "<5岁", "5-64岁", "≥65岁"];

% Set the safe reading engine as the default CSV reader
read_csv = @safe_read_csv;

%% ===================== 2. Build Global Fixed Hospital ID Dictionary =====================
disp('Phase 1: Scanning clinical datasets to establish global Hospital ID dictionary...');
all_hospitals = [];
for p = 1:length(periods)
    % Scanning all 4 clinical streams to capture any hospital that reported at least one item
    files = {sprintf('data_processed/a_inpatient_data_%s.csv', periods{p}), ...
             sprintf('data_processed/a_outpatient_data_%s.csv', periods{p}), ...
             sprintf('data_processed/a_oxygen_data_%s.csv', periods{p}), ...
             sprintf('data_processed/a_test_data_%s.csv', periods{p})};
             
    for f = 1:length(files)
        if isfile(files{f})
            opts = detectImportOptions(files{f});
            % Read only the hospital_name column for speed
            opts.SelectedVariableNames = {'hospital_name'};
            opts.VariableNamingRule = 'preserve'; 
            % Force string type to prevent categorical conversion errors
            opts = setvartype(opts, 'hospital_name', 'string');
            tmp_df = readtable(files{f}, opts); 
            all_hospitals = [all_hospitals; string(tmp_df.hospital_name)];
        end
    end
end

unique_hospitals = sort(unique(all_hospitals));
unique_hospitals(ismissing(unique_hospitals) | unique_hospitals == "") = [];
num_hosp = length(unique_hospitals);

fprintf('  -> Identification complete: %d globally unique hospitals locked.\n', num_hosp);

% Warning if the count does not match the expected 103 target hospitals
if num_hosp ~= 103
    warning('Total hospitals (%d) does not match expected target (103). Verify source data.', num_hosp);
end

global_ids = arrayfun(@(x) sprintf('HOSP_%03d', x), 1:num_hosp, 'UniformOutput', false)';
Hosp_Dict = dictionary(unique_hospitals, string(global_ids));

%% ===================== 3. Multi-Stream Joint Processing =====================
disp('Phase 2: Aggregating clinical data streams by time period...');

for p = 1:length(periods)
    target_period = periods{p};
    fprintf('\n>>> Processing Time Slice: [%s]\n', target_period);
    
    % --- 3.1 Load Clinical Datasets ---
    f_ip = sprintf('data_processed/a_inpatient_data_%s.csv', target_period);
    f_op = sprintf('data_processed/a_outpatient_data_%s.csv', target_period);
    f_ox = sprintf('data_processed/a_oxygen_data_%s.csv', target_period);
    f_ts = sprintf('data_processed/a_test_data_%s.csv', target_period);
    
    df_ip = table(); df_op = table(); df_ox = table(); df_ts = table();
    
    % Helper function for Age Group categorization (Keep original Chinese labels)
    calc_age_grp = @(ages) categorical( ...
        (ages < 5).*1 + (ages >= 5 & ages < 65).*2 + (ages >= 65).*3, ...
        [1, 2, 3], ["<5岁", "5-64岁", "≥65岁"]);
    
    if isfile(f_ip)
        df_ip = read_csv(f_ip); 
        df_ip.Date = datetime(string(df_ip.Clean_Combined_Date), 'InputFormat', 'yyyy-MM-dd');
        df_ip.HospCat = categorical(df_ip.hospital_name); 
        df_ip.True_UID = string(df_ip.hospital_name) + "_" + string(df_ip.patient_code); 
        df_ip.NumAge = str2double(string(df_ip.age));
        df_ip.AgeGroup = calc_age_grp(df_ip.NumAge);
        
        df_ip.LOS_Days_Num = str2double(string(df_ip.LOS_Days));
        df_ip.ICU_LOS_Days_Num = str2double(string(df_ip.ICU_LOS_Days));
        df_ip.Flag_ICU_Bool = string(df_ip.Flag_ICU) == "true" | string(df_ip.Flag_ICU) == "1";
        df_ip.Flag_Death_Bool = string(df_ip.Flag_Death) == "true" | string(df_ip.Flag_Death) == "1";
    end
    
    if isfile(f_op)
        df_op = read_csv(f_op); 
        df_op.Date = datetime(string(df_op.Clean_Combined_Date), 'InputFormat', 'yyyy-MM-dd');
        df_op.HospCat = categorical(df_op.hospital_name);
        df_op.True_UID = string(df_op.hospital_name) + "_" + string(df_op.patient_code); 
        df_op.NumAge = str2double(string(df_op.age));
        df_op.AgeGroup = calc_age_grp(df_op.NumAge);
        
        has_ip = ~ismissing(df_op.inpatient_code) & string(df_op.inpatient_code) ~= "" & string(upper(df_op.inpatient_code)) ~= "NA";
        flag_adm = string(df_op.Flag_Admitted) == "true" | string(df_op.Flag_Admitted) == "1";
        df_op.Trans_Mask = has_ip | flag_adm;
        df_op.Flag_Death_Bool = string(df_op.Flag_Death) == "true" | string(df_op.Flag_Death) == "1";
    end
    
    if isfile(f_ts)
        df_ts = read_csv(f_ts); 
        df_ts.Date = datetime(string(df_ts.Clean_Combined_Date), 'InputFormat', 'yyyy-MM-dd');
        df_ts.HospCat = categorical(df_ts.hospital_name);
        df_ts.True_UID = string(df_ts.hospital_name) + "_" + string(df_ts.patient_code); 
    end
    
    % --- 3.2 Match Oxygen Therapy Records ---
    if isfile(f_ox)
        df_ox = read_csv(f_ox);
        df_ox.True_UID = string(df_ox.hospital_name) + "_" + string(df_ox.patient_code); 
        
        if ~isempty(df_ip)
            [uniq_ip_uid, u_idx] = unique(df_ip.True_UID);
            uniq_ip_age = df_ip.NumAge(u_idx);
            age_dict = dictionary(uniq_ip_uid, uniq_ip_age);
            
            % Strictly filter oxygen records to hospitalized patients only
            ox_valid_mask = isKey(age_dict, df_ox.True_UID);
            df_ox = df_ox(ox_valid_mask, :);
            df_ox.Date = datetime(string(df_ox.Clean_Combined_Date), 'InputFormat', 'yyyy-MM-dd');
            df_ox.NumAge = age_dict(df_ox.True_UID); 
            df_ox.AgeGroup = calc_age_grp(df_ox.NumAge);
            df_ox.HospCat = categorical(df_ox.hospital_name);
            df_ox.Oxygen_Days_Num = str2double(string(df_ox.Oxygen_Days));
            
            fprintf('  -> Oxygen Cleanup: Filtered to hospitalized patients. Remaining: %d.\n', height(df_ox));
        else
            df_ox = table(); 
            fprintf('  -> Oxygen Cleanup: No inpatient data found. Isolated oxygen records cleared.\n');
        end
    end
    
    % --- 3.3 Initialize Consolidated Summary Table ---
    num_rows = num_hosp * length(age_groups);
    Summary = table('Size', [num_rows, 31], ...
        'VariableTypes', {'string', 'string', 'string', 'datetime', 'datetime', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double', 'double'}, ...
        'VariableNames', {'Global_Hospital_ID', 'Hospital_Name', 'Age_Group', 'Global_First_Date', 'Global_Last_Date', 'Global_Reporting_Duration_Days', 'Total_Infected_Distinct_Patients', 'Annualized_Infected_Patients', 'Global_Testing_Duration_Days', 'Total_Tested_Distinct_Patients', 'Annualized_Tested_Patients', 'OP_Visits', 'OP_Distinct_Patients', 'OP_to_IP_Transfers', 'OP_to_IP_Distinct_Patients', 'IP_Admissions', 'IP_Distinct_Patients', 'Median_LOS_Days', 'LOS_Valid_Sample', 'IP_ICU_Entries', 'IP_ICU_Distinct_Patients', 'Median_ICU_LOS_Days', 'ICU_LOS_Valid_Sample', 'IP_Oxygen_Entries', 'IP_Oxygen_Distinct_Patients', 'Median_IP_Oxygen_Days', 'IP_Oxygen_Valid_Sample', 'IP_Death_Entries', 'IP_Death_Distinct_Patients', 'Total_Death_Distinct_Patients', 'TEMP_Row_Index'});
    
    Summary.Median_LOS_Days(:) = NaN; Summary.Median_ICU_LOS_Days(:) = NaN; Summary.Median_IP_Oxygen_Days(:) = NaN;
    
    % --- 3.4 Inner Statistics Calculation ---
    row_idx = 1;
    for h = 1:num_hosp
        hosp_str = unique_hospitals(h);
        hosp_cat = categorical(hosp_str);
        
        for a = 1:length(age_groups)
            grp_str = age_groups(a);
            
            Summary.Global_Hospital_ID(row_idx) = Hosp_Dict(hosp_str);
            Summary.Hospital_Name(row_idx)      = hosp_str;
            Summary.Age_Group(row_idx)          = grp_str;
            
            if grp_str == "全年龄段(总计)"
                ip_idx = (~isempty(df_ip)) & (df_ip.HospCat == hosp_cat);
                op_idx = (~isempty(df_op)) & (df_op.HospCat == hosp_cat);
                ox_idx = (~isempty(df_ox)) & (df_ox.HospCat == hosp_cat);
                ts_idx = (~isempty(df_ts)) & (df_ts.HospCat == hosp_cat);
            else
                ip_idx = (~isempty(df_ip)) & (df_ip.HospCat == hosp_cat) & (df_ip.AgeGroup == grp_str);
                op_idx = (~isempty(df_op)) & (df_op.HospCat == hosp_cat) & (df_op.AgeGroup == grp_str);
                ox_idx = (~isempty(df_ox)) & (df_ox.HospCat == hosp_cat) & (df_ox.AgeGroup == grp_str);
                ts_idx = false; 
            end
            
            all_inf_uids   = string.empty(0,1);
            all_inf_dates  = datetime.empty(0,1);
            all_death_uids = string.empty(0,1);
            
            % [Outpatient Processing]
            if ~isempty(df_op) && any(op_idx)
                sub_op = df_op(op_idx, :);
                Summary.OP_Visits(row_idx) = height(sub_op);
                Summary.OP_Distinct_Patients(row_idx) = length(unique(sub_op.True_UID)); 
                all_inf_uids = [all_inf_uids; sub_op.True_UID];
                all_inf_dates = [all_inf_dates; sub_op.Date];
                Summary.OP_to_IP_Transfers(row_idx) = sum(sub_op.Trans_Mask);
                Summary.OP_to_IP_Distinct_Patients(row_idx) = length(unique(sub_op.True_UID(sub_op.Trans_Mask)));
                all_death_uids = [all_death_uids; sub_op.True_UID(sub_op.Flag_Death_Bool)];
            end
            
            % [Inpatient Processing]
            if ~isempty(df_ip) && any(ip_idx)
                sub_ip = df_ip(ip_idx, :);
                Summary.IP_Admissions(row_idx) = height(sub_ip);
                Summary.IP_Distinct_Patients(row_idx) = length(unique(sub_ip.True_UID)); 
                all_inf_uids = [all_inf_uids; sub_ip.True_UID];
                all_inf_dates = [all_inf_dates; sub_ip.Date];
                Summary.Median_LOS_Days(row_idx) = median(sub_ip.LOS_Days_Num, 'omitnan');
                Summary.LOS_Valid_Sample(row_idx) = sum(~isnan(sub_ip.LOS_Days_Num));
                Summary.IP_ICU_Entries(row_idx) = sum(sub_ip.Flag_ICU_Bool);
                Summary.IP_ICU_Distinct_Patients(row_idx) = length(unique(sub_ip.True_UID(sub_ip.Flag_ICU_Bool)));
                icu_los = sub_ip.ICU_LOS_Days_Num(sub_ip.Flag_ICU_Bool);
                Summary.Median_ICU_LOS_Days(row_idx) = median(icu_los, 'omitnan');
                Summary.ICU_LOS_Valid_Sample(row_idx) = sum(~isnan(icu_los));
                Summary.IP_Death_Entries(row_idx) = sum(sub_ip.Flag_Death_Bool);
                Summary.IP_Death_Distinct_Patients(row_idx) = length(unique(sub_ip.True_UID(sub_ip.Flag_Death_Bool)));
                all_death_uids = [all_death_uids; sub_ip.True_UID(sub_ip.Flag_Death_Bool)];
            end
            
            % [Oxygen Processing]
            if ~isempty(df_ox) && any(ox_idx)
                sub_ox = df_ox(ox_idx, :);
                Summary.IP_Oxygen_Entries(row_idx) = height(sub_ox);
                Summary.IP_Oxygen_Distinct_Patients(row_idx) = length(unique(sub_ox.True_UID)); 
                Summary.Median_IP_Oxygen_Days(row_idx) = median(sub_ox.Oxygen_Days_Num, 'omitnan');
                Summary.IP_Oxygen_Valid_Sample(row_idx) = sum(~isnan(sub_ox.Oxygen_Days_Num));
            end
            
            % [Test Denominator Processing]
            if ~isempty(df_ts) && any(ts_idx)
                sub_ts = df_ts(ts_idx, :);
                Summary.Total_Tested_Distinct_Patients(row_idx) = length(unique(sub_ts.True_UID)); 
                ts_dates = sub_ts.Date(~isnat(sub_ts.Date));
                if ~isempty(ts_dates)
                    dur_ts = days(max(ts_dates) - min(ts_dates)) + 1;
                    Summary.Global_Testing_Duration_Days(row_idx) = dur_ts;
                    if dur_ts > 0
                        Summary.Annualized_Tested_Patients(row_idx) = Summary.Total_Tested_Distinct_Patients(row_idx) * 365.25 / dur_ts;
                    end
                end
            end
            
            % [Consolidated Deduplicated Metrics]
            Summary.Total_Infected_Distinct_Patients(row_idx) = length(unique(all_inf_uids));
            Summary.Total_Death_Distinct_Patients(row_idx) = length(unique(all_death_uids));
            
            if isdatetime(all_inf_dates)
                all_inf_dates(isnat(all_inf_dates)) = [];
            end
            
            if ~isempty(all_inf_dates)
                Summary.Global_First_Date(row_idx) = min(all_inf_dates);
                Summary.Global_Last_Date(row_idx)  = max(all_inf_dates);
                dur_inf = days(max(all_inf_dates) - min(all_inf_dates)) + 1;
                Summary.Global_Reporting_Duration_Days(row_idx) = dur_inf;
                
                if dur_inf > 0
                    Summary.Annualized_Infected_Patients(row_idx) = Summary.Total_Infected_Distinct_Patients(row_idx) * 365.25 / dur_inf;
                end
            end
            
            row_idx = row_idx + 1;
        end
    end
    
    % --- 3.5 Post-processing and Clean Export ---
    Summary = removevars(Summary, 'TEMP_Row_Index'); 
    export_Sum = Summary;
    
    export_Sum.Global_First_Date = fillmissing(string(export_Sum.Global_First_Date, 'yyyy-MM-dd'), 'constant', "NA");
    export_Sum.Global_Last_Date  = fillmissing(string(export_Sum.Global_Last_Date, 'yyyy-MM-dd'), 'constant', "NA");
    
    % Only show national denominators for the "Total" group
    not_overall = export_Sum.Age_Group ~= "全年龄段(总计)";
    export_Sum.Total_Tested_Distinct_Patients(not_overall) = NaN;
    export_Sum.Annualized_Tested_Patients(not_overall)     = NaN;
    export_Sum.Global_Testing_Duration_Days(not_overall)   = NaN;
    
    out_name = sprintf('data/b_cross_summary_%s.xlsx', target_period);
    writetable(export_Sum, out_name);
    fprintf('  => Exported period summary: %s\n', out_name);
end
disp('==================================================');
disp('Step 0 Loop complete. All periods processed.');


%% ===================== 4. Geographic & Population Overview =====================
disp('Calculating global geographic distribution overview...');

base_file = 'data/b_cross_summary_overall_23to25.xlsx';
if isfile(base_file)
    base_df = readtable(base_file, 'VariableNamingRule', 'preserve');
    
    % Loading hospital info to count unique Provinces and Cities
    h_info_path = 'data_original/hospital_info.xlsx';
    if isfile(h_info_path)
        h_info = readtable(h_info_path, 'VariableNamingRule', 'preserve');
        % Filter only the hospitals identified in current clinical data
        matched_rows = ismember(string(h_info.hospital_name), unique_hospitals);
        active_info = h_info(matched_rows, :);
        num_provinces = length(unique(strtrim(string(active_info.province))));
        num_cities    = length(unique(strtrim(string(active_info.city))));
    else
        num_provinces = 0; num_cities = 0;
    end
    
    % Case count extraction for major age groups
    total_cases = sum(base_df.Total_Infected_Distinct_Patients(string(base_df.Age_Group) == "全年龄段(总计)"), 'omitnan');
    child_cases = sum(base_df.Total_Infected_Distinct_Patients(string(base_df.Age_Group) == "<5岁"), 'omitnan');
    elder_cases = sum(base_df.Total_Infected_Distinct_Patients(string(base_df.Age_Group) == "≥65岁"), 'omitnan');
    
    child_pct = (child_cases / total_cases) * 100;
    elder_pct = (elder_cases / total_cases) * 100;
    
    % Terminal report
    fprintf('\n%s\n', repmat('-', 1, 40));
    fprintf('Baseline Clinical Overview (Total %d Hospitals):\n', num_hosp);
    fprintf('%s\n', repmat('-', 1, 40));
    fprintf('  - Total hospitals identified: %d\n', num_hosp);
    fprintf('  - Total provinces involved:   %d\n', num_provinces);
    fprintf('  - Total cities involved:      %d\n', num_cities);
    fprintf('  - Total distinct cases:       %d\n', total_cases);
    fprintf('  - <5Y Cases (n):              %d (%.1f%%)\n', child_cases, child_pct);
    fprintf('  - >=65Y Cases (n):            %d (%.1f%%)\n', elder_cases, elder_pct);
    fprintf('%s\n\n', repmat('-', 1, 40));
end


%% ===================== Helper Function =====================
% Safe reading engine: Forces all columns to string to prevent precision folding
function df = safe_read_csv(filename)
    opts = detectImportOptions(filename, 'VariableNamingRule', 'preserve');
    all_vars = opts.VariableNames;
    opts = setvartype(opts, all_vars, 'string');
    df = readtable(filename, opts);
end
