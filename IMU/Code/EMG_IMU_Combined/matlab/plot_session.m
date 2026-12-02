function plot_session(folder,destination)
% Static bench evidence from the exported raw measurements.
e=readtable(fullfile(folder,'emg.csv'),'TextType','string');
i=readtable(fullfile(folder,'imu.csv'));
f=figure('Visible','off','Color','w','Position',[50 50 1450 1000]);
clean=onCleanup(@()close(f));
layout=tiledlayout(f,4,2,'TileSpacing','compact','Padding','compact');
for k=1:2
    if k==1,mode="T";label='CH1 / internal test (synthetic)';else,mode="E";label='CH1 / external input, no person attached';end
    rows=find(e.mode==mode);ax=nexttile(layout);
    if ~isempty(rows)
        rows=rows(e.device_time_s(rows)<e.device_time_s(rows(1))+2);
        plot(ax,e.device_time_s(rows)-e.device_time_s(rows(1)),e.ch1_uV_nominal(rows),'Color',[.13 .43 .70]);
    end
    title(ax,label);xlabel(ax,'Time within mode / s');ylabel(ax,'Raw input / nominal uV');grid(ax,'on');
end
colors=[.15 .46 .76;.91 .45 .20;.49 .39 .69];
for sensor=1:3
    for kind=1:2
        ax=nexttile(layout);hold(ax,'on');
        if kind==1,names={'ax_g','ay_g','az_g'};unit='Acceleration / g';else,names={'gx_deg_s','gy_deg_s','gz_deg_s'};unit='Angular velocity / deg/s';end
        for a=1:3,plot(ax,i.device_time_s,i.(sprintf('imu%d_%s',sensor,names{a})),'Color',colors(a,:));end
        title(ax,sprintf('IMU %d / raw, uncalibrated',sensor));ylabel(ax,unit);xlabel(ax,'Shared device time / s');grid(ax,'on');
        if sensor==1,legend(ax,{'X','Y','Z'},'Location','best','Orientation','horizontal');end
    end
end
title(layout,'BME3201 combined bench validation / CH1 + three IMUs / CH2-6 reserved','FontWeight','bold');
exportgraphics(f,destination,'Resolution',160);
end
