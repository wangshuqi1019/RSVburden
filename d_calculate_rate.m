clc; clear;
rng(10000); % Maintain consistency for reproducibility

% =========================================================================
% RSV Incidence Estimation Pipeline: Monte Carlo Simulation (Filtered Only)
%
% Goal: Extrapolate hospital-level RSV case counts to city, province, and 
% national levels. This version restricted to QC-passed (Filtered) data.
% =========================================================================

%% ===================== 1. User Configuration =====================
periods = {'2023_2024', '2024_2025'};
N_MC = 10000; 

if ~exist('results', 'dir'), mkdir('results'); end

% Data column mapping definitions
Cols.HospID = 'Global_Hospital_ID';
Cols.HospName = 'Hospital_Name'; 
Cols.Days = 'Global_Reporting_Duration_Days';
Cols.HospBeds = 'hospital_total_beds';
Cols.CityBedTotal = 'Selected_City_Beds_10k';
Cols.ElderPop = 'city_elder_pop_10k';
Cols.ChildPop = 'city_child_pop_10k';
Cols.CityName = 'city';
Cols.Econ = 'economy_4';
Cols.Prov = 'province';
Cols.AgeGroup = 'Age_Group';

% Define tasks: [Name, ExcelColumn, Group, QC_Limit]
Tasks = struct();
idx = 1;
% Elder Indicators (>=65Y)
Tasks(idx).Name = 'ElderHosp';  Tasks(idx).ExcelCol = 'IP_Distinct_Patients';       Tasks(idx).Group = 'Elder'; Tasks(idx).Limit = [10, 320]; idx=idx+1;
Tasks(idx).Name = 'ElderOutp';  Tasks(idx).ExcelCol = 'OP_Distinct_Patients';       Tasks(idx).Group = 'Elder'; Tasks(idx).Limit = [];        idx=idx+1;
Tasks(idx).Name = 'ElderDeath'; Tasks(idx).ExcelCol = 'IP_Death_Distinct_Patients'; Tasks(idx).Group = 'Elder'; Tasks(idx).Limit = [];        idx=idx+1; 
% Child Indicators (<5Y)
Tasks(idx).Name = 'ChildHosp';  Tasks(idx).ExcelCol = 'IP_Distinct_Patients';       Tasks(idx).Group = 'Child'; Tasks(idx).Limit = [50, 1580];idx=idx+1;
Tasks(idx).Name = 'ChildOutp';  Tasks(idx).ExcelCol = 'OP_Distinct_Patients';       Tasks(idx).Group = 'Child'; Tasks(idx).Limit = [];        idx=idx+1;
Tasks(idx).Name = 'ChildDeath'; Tasks(idx).ExcelCol = 'IP_Death_Distinct_Patients'; Tasks(idx).Group = 'Child'; Tasks(idx).Limit = [];        idx=idx+1; 

%% ===================== 2. Annual Processing Loop =====================
for p = 1:length(periods)
    current_period = periods{p};
    input_file = sprintf('data/c_data_input_%s.xlsx', current_period);
    
    fprintf('\n%s\n', repmat('=', 1, 75));
    fprintf('>>> Processing Annual Data (Filtered Scope): [%s]\n', current_period);
    
    if ~isfile(input_file)
        fprintf('  ! File not found: %s. Skipping.\n', input_file); continue;
    end
    
    data = readtable(input_file, 'VariableNamingRule', 'preserve');
    data.(Cols.CityName) = string(data.(Cols.CityName));
    data.(Cols.Prov)     = string(data.(Cols.Prov));
    data.(Cols.Econ)     = string(data.(Cols.Econ));
    data.(Cols.HospName) = string(data.(Cols.HospName));
    if ismember(Cols.AgeGroup, data.Properties.VariableNames), data.(Cols.AgeGroup) = string(data.(Cols.AgeGroup)); end
    
    % Verify reporting source
    ip_sum_file = sprintf('data/a_inpatient_summary_%s.xlsx', current_period);
    op_sum_file = sprintf('data/a_outpatient_summary_%s.xlsx', current_period);
    if isfile(ip_sum_file), t_ip = readtable(ip_sum_file, 'VariableNamingRule', 'preserve'); reported_ip_hosp = unique(string(t_ip.Hospital_Name)); else, reported_ip_hosp = string.empty; end
    if isfile(op_sum_file), t_op = readtable(op_sum_file, 'VariableNamingRule', 'preserve'); reported_op_hosp = unique(string(t_op.Hospital_Name)); else, reported_op_hosp = string.empty; end

    [unique_cities, u_idx] = unique(data.(Cols.CityName), 'stable');
    city_meta = data(u_idx, {Cols.CityName, Cols.Prov, Cols.Econ});
    num_hosp_raw = length(unique(data.(Cols.HospID)));
    fprintf('    [Raw Census] %d cities, %d hospitals identified.\n', height(city_meta), num_hosp_raw);
    
    % Economic Mapping
    econ_numeric = zeros(height(city_meta), 1);
    econ_numeric(string(city_meta.(Cols.Econ)) == "Eastern") = 1;
    econ_numeric(string(city_meta.(Cols.Econ)) == "Central") = 2;
    econ_numeric(string(city_meta.(Cols.Econ)) == "Western") = 3;
    econ_numeric(string(city_meta.(Cols.Econ)) == "Northeastern") = 4;
    city_meta.EconLabel = econ_numeric;
    city_meta = sortrows(city_meta, {'EconLabel', Cols.Prov, Cols.CityName});
    sorted_cities = city_meta.(Cols.CityName);
    num_cities = length(sorted_cities);
    
    %% ===================== 3. Monte Carlo Simulation Engine =====================
    fprintf('    -> Executing Monte Carlo inference (MC n=%d)...\n', N_MC);
    SimResults = struct(); 
    for k = 1:length(Tasks), SimResults.(Tasks(k).Name) = nan(N_MC, num_cities); end
    
    PopStore.Elder = zeros(1, num_cities); PopStore.Child = zeros(1, num_cities);
    CityMedians = table();
    CityMedians.City = sorted_cities;
    CityMedians.Province = city_meta.(Cols.Prov);
    CityMedians.EconLabel = city_meta.EconLabel; 
    
    % Pre-allocate Median columns for QC filtering
    for k = 1:length(Tasks), CityMedians.([Tasks(k).Name, '_Med']) = nan(num_cities, 1); end

    for i = 1:num_cities
        c_name = sorted_cities(i); 
        c_data = data(data.(Cols.CityName) == c_name, :);
        for k = 1:length(Tasks)
            task = Tasks(k);
            if strcmp(task.Group, 'Elder')
                t_age = ">=65"; population = c_data{1, Cols.ElderPop}; PopStore.Elder(i) = population;
            else
                t_age = "<5"; population = c_data{1, Cols.ChildPop}; PopStore.Child(i) = population;
            end
            
            c_data_age = c_data(string(c_data.(Cols.AgeGroup)) == t_age, :);
            if isempty(c_data_age), continue; end
            
            report_list = reported_ip_hosp;
            if contains(task.ExcelCol, 'OP_'), report_list = reported_op_hosp; end
            
            is_active = ismember(string(c_data_age.(Cols.HospName)), report_list);
            annual_c = (c_data_age{:, task.ExcelCol} ./ c_data_age{:, Cols.Days}) * 365; 
            annual_c(~is_active) = NaN; 
            annual_c(is_active & annual_c == 0) = 0.1; 
            
            valid_h = ~isnan(annual_c);
            if ~any(valid_h), continue; end
            
            v_cases = annual_c(valid_h);
            v_beds  = sum(c_data_age{valid_h, Cols.HospBeds}, 'omitnan');
            samples = normrnd(repmat(v_cases', N_MC, 1), repmat(sqrt(v_cases'), N_MC, 1));
            samples(samples < 0) = 0;
            
            dist = ((sum(samples, 2) / v_beds) * c_data_age{1, Cols.CityBedTotal}) / population * 100000;
            SimResults.(task.Name)(:, i) = dist;
            CityMedians.([task.Name, '_Med'])(i) = median(dist, 'omitnan');
        end
    end
    
    %% ===================== 4. Multi-Level Aggregation (Filtered Only) =====================
    AnnualOutputData = struct(); 
    Groups = unique({Tasks.Group});
    
    for g = 1:length(Groups)
        grp = Groups{g}; 
        g_idx = find(strcmp({Tasks.Group}, grp));
        weights_all = PopStore.(grp); 
        
        % 4.1 Apply QC Limits to select Filtered Cities
        is_valid = true(num_cities, 1);
        for k = g_idx
            lim = Tasks(k).Limit;
            if ~isempty(lim)
                is_valid = is_valid & (CityMedians.([Tasks(k).Name, '_Med']) >= lim(1)) & (CityMedians.([Tasks(k).Name, '_Med']) <= lim(2));
            end
        end
        
        % Generate Filtered City Table
        Filt_City = CityMedians(is_valid, 1:3); 
        for k = g_idx
            tn = Tasks(k).Name; s_vals = SimResults.(tn); 
            Filt_City.([tn, '_Med']) = median(s_vals(:, is_valid), 1, 'omitnan')';
            Filt_City.([tn, '_Low']) = quantile(s_vals(:, is_valid), 0.025, 1)';
            Filt_City.([tn, '_Up'])  = quantile(s_vals(:, is_valid), 0.975, 1)';
            Filt_City.([tn, '_SE'])  = std(s_vals(:, is_valid), 0, 1, 'omitnan')';
        end
        
        % 4.2 Aggregate to Province and Country
        w_filt = weights_all; w_filt(~is_valid) = 0; % Use weights only for valid cities
        u_provs_f = unique(Filt_City.Province, 'stable');
        Filt_Prov = table(u_provs_f, 'VariableNames', {'Province'});
        Filt_Country = table("China", 'VariableNames', {'Country'});
        
        for k = g_idx
            tn = Tasks(k).Name;
            [fm, fl, fu, fs] = weighted_agg(SimResults.(tn), CityMedians.Province, u_provs_f, w_filt);
            Filt_Prov.([tn, '_Med']) = fm; Filt_Prov.([tn, '_Low']) = fl; Filt_Prov.([tn, '_Up']) = fu; Filt_Prov.([tn, '_SE']) = fs;
            
            [nm, nl, nu, ns] = weighted_agg(SimResults.(tn), repmat("China", num_cities, 1), "China", w_filt);
            Filt_Country.([tn, '_Med']) = nm; Filt_Country.([tn, '_Low']) = nl; Filt_Country.([tn, '_Up']) = nu; Filt_Country.([tn, '_SE']) = ns;
        end
        
        % Census Log
        idx_hosp_filt = ismember(data.(Cols.CityName), Filt_City.City);
        fprintf('      - [%s Group] Remaining after filtering: %d cities, %d hospitals\n', grp, height(Filt_City), length(unique(data.(Cols.HospID)(idx_hosp_filt))));

        % Assign to 6-sheet output structure
        AnnualOutputData.(sprintf('%s_Filt_City', grp))    = add_country_col(Filt_City);
        AnnualOutputData.(sprintf('%s_Filt_Prov', grp))    = add_country_col(Filt_Prov);
        AnnualOutputData.(sprintf('%s_Filt_Country', grp)) = Filt_Country;
    end
    
    excel_fn = sprintf('results/d_Rate_Results_%s.xlsx', current_period); 
    if isfile(excel_fn), delete(excel_fn); end
    s_names = fieldnames(AnnualOutputData);
    for s = 1:length(s_names), writetable(AnnualOutputData.(s_names{s}), excel_fn, 'Sheet', s_names{s}); end
end

%% ===================== 5. Multi-year Pooled Smoothing =====================
fprintf('\n%s\n', repmat('-', 75));
fprintf('>>> Starting bi-annual pooled merging (overall_23to25) <<<\n');
pooled_period = 'overall_23to25';
xlsx1 = sprintf('results/d_Rate_Results_%s.xlsx', periods{1}); 
xlsx2 = sprintf('results/d_Rate_Results_%s.xlsx', periods{2}); 
out_xlsx = sprintf('results/d_Rate_Results_%s.xlsx', pooled_period); 

if isfile(xlsx1) && isfile(xlsx2)
    sheets = sheetnames(xlsx1); PooledOutput = struct();
    for s = 1:length(sheets)
        sheet = string(sheets(s));
        T1 = readtable(xlsx1, 'Sheet', sheet, 'VariableNamingRule', 'preserve');
        T2 = readtable(xlsx2, 'Sheet', sheet, 'VariableNamingRule', 'preserve');
        T_stack = [T1; T2];
        key_col = 'Province'; 
        if ismember('City', T_stack.Properties.VariableNames), key_col = 'City'; end
        if ismember('Country', T_stack.Properties.VariableNames) && ~ismember('Province', T_stack.Properties.VariableNames), key_col = 'Country'; end
        
        num_vars = T_stack.Properties.VariableNames(varfun(@isnumeric, T_stack, 'OutputFormat', 'uniform'));
        num_vars = setdiff(num_vars, {'EconLabel', 'Country'});
        T_pooled = groupsummary(T_stack, key_col, 'mean', num_vars);
        [~, uidx] = unique(T_stack.(key_col), 'stable');
        T_final = innerjoin(T_pooled, T_stack(uidx, setdiff(T_stack.Properties.VariableNames, num_vars)), 'Keys', key_col);
        for v = 1:length(num_vars), T_final.Properties.VariableNames{['mean_', num_vars{v}]} = num_vars{v}; end
        T_final.GroupCount = [];
        
        if ismember('Country', T_final.Properties.VariableNames) && ~ismember('Province', T_final.Properties.VariableNames), PooledOutput.(sheet) = T_final; 
        else, PooledOutput.(sheet) = add_country_col(T_final); end
    end
    if isfile(out_xlsx), delete(out_xlsx); end
    p_sheets = fieldnames(PooledOutput);
    for s = 1:length(p_sheets), writetable(PooledOutput.(p_sheets{s}), out_xlsx, 'Sheet', p_sheets{s}); end
    
    % Pooled Census Report
    try
        data_ov = readtable(sprintf('data/c_data_input_%s.xlsx', pooled_period), 'VariableNamingRule', 'preserve');
        fprintf('    [Raw] Overall total %d cities, %d hospitals\n', length(unique(string(data_ov.city))), length(unique(data_ov.Global_Hospital_ID)));
        for grp = ["Child", "Elder"]
            filt_cities = PooledOutput.(grp+"_Filt_City").City;
            num_filt_h = length(unique(data_ov.Global_Hospital_ID(ismember(string(data_ov.city), string(filt_cities)))));
            fprintf('      - [%s Group] Remaining after filtering: %d cities, %d hospitals\n', grp, length(filt_cities), num_filt_h);
        end
    catch, fprintf('    (Notice: overall census file not found for log)\n'); end
end
disp('Run completed! Filtered results exported to Excel.');

%% ===================== Helper Functions =====================
function [m, l, u, s] = weighted_agg(samples, geo_col, target_list, weights)
    n = length(target_list); m = nan(n, 1); l = nan(n, 1); u = nan(n, 1); s = nan(n, 1);
    for i = 1:n
        idx = (geo_col == target_list(i)); if ~any(idx), continue; end
        w = weights(idx); v_mask = ~isnan(samples(1, idx)); if ~any(v_mask), continue; end
        sub_s = samples(:, idx); sub_s = sub_s(:, v_mask); sub_w = w(v_mask);
        if sum(sub_w) == 0, continue; end
        agg_dist = (sub_s * sub_w') / sum(sub_w);
        m(i) = median(agg_dist, 'omitnan'); l(i) = quantile(agg_dist, 0.025); u(i) = quantile(agg_dist, 0.975); s(i) = std(agg_dist, 'omitnan');
    end
end

function T = add_country_col(T)
    if ~any(strcmp(T.Properties.VariableNames, 'Country')), T = [table(repmat("China", height(T), 1), 'VariableNames', {'Country'}), T];
    else, T = movevars(T, 'Country', 'Before', 1); end
end
